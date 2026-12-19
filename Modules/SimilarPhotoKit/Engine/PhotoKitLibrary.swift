import AppKit
import CoreGraphics
import Foundation
import Photos

// MARK: - Source

/// Reads image assets of the *照片* app's library through PhotoKit. Thumbnails come from the
/// library's local renderings: iCloud is never asked during a scan, so a photo that has no
/// local rendering is skipped rather than downloaded.
public final class PhotoKitLibrarySource: PhotoLibrarySource, @unchecked Sendable {
    // `fetchResult` is only touched under `lock`; PHFetchResult and PHImageManager are safe
    // to read from any thread.
    private let lock = NSLock()
    private var fetchResult: PHFetchResult<PHAsset>?

    public init() {}

    public func loadAssets() -> [PhotoLibraryAsset] {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        options.includeHiddenAssets = false
        // Bursts stay collapsed to the photo the *照片* app shows for them.
        let result = PHAsset.fetchAssets(with: .image, options: options)

        lock.lock()
        fetchResult = result
        lock.unlock()

        var assets: [PhotoLibraryAsset] = []
        assets.reserveCapacity(result.count)
        for index in 0..<result.count {
            if Task.isCancelled { break }
            let asset = result.object(at: index)
            assets.append(
                PhotoLibraryAsset(
                    localIdentifier: asset.localIdentifier,
                    pixelWidth: asset.pixelWidth,
                    pixelHeight: asset.pixelHeight,
                    creationDate: asset.creationDate ?? asset.modificationDate ?? .distantPast,
                    index: index
                )
            )
        }
        return assets
    }

    public func thumbnail(for asset: PhotoLibraryAsset, maxPixelSize: Int) -> CGImage? {
        guard let phAsset = phAsset(for: asset) else { return nil }
        return PhotoKitImageLoader.requestImage(for: phAsset, maxPixelSize: maxPixelSize, allowNetwork: false)
    }

    public func resourceInfo(for asset: PhotoLibraryAsset) -> PhotoLibraryResourceInfo? {
        guard let phAsset = phAsset(for: asset) else { return nil }
        let resources = PHAssetResource.assetResources(for: phAsset)
        guard !resources.isEmpty else { return nil }
        let original = resources.first { $0.type == .photo } ?? resources[0]
        // The space a photo takes is its original plus any edit and Live Photo video.
        let sizes = resources.compactMap(Self.fileSize(of:))
        return PhotoLibraryResourceInfo(
            fileName: original.originalFilename,
            sizeBytes: sizes.isEmpty ? nil : sizes.reduce(0, &+)
        )
    }

    /// PhotoKit has no public API for a resource's size; `fileSize` is a long-standing
    /// key-value property. It is read only when the resource answers to it, so an SDK without
    /// it leaves the size unknown instead of raising.
    private static func fileSize(of resource: PHAssetResource) -> UInt64? {
        guard resource.responds(to: NSSelectorFromString("fileSize")) else { return nil }
        guard let number = resource.value(forKey: "fileSize") as? NSNumber else { return nil }
        let value = number.int64Value
        return value > 0 ? UInt64(value) : nil
    }

    private func phAsset(for asset: PhotoLibraryAsset) -> PHAsset? {
        lock.lock()
        let result = fetchResult
        lock.unlock()
        if let result, asset.index >= 0, asset.index < result.count {
            let candidate = result.object(at: asset.index)
            if candidate.localIdentifier == asset.localIdentifier {
                return candidate
            }
        }
        return PHAsset.fetchAssets(withLocalIdentifiers: [asset.localIdentifier], options: nil).firstObject
    }
}

// MARK: - Images for display

public enum PhotoKitImageLoader {
    /// A rendering of a library photo for display, at most `maxPixelSize` on its longer side.
    /// May download from iCloud when the Mac keeps only optimized copies.
    public static func image(localIdentifier: String, maxPixelSize: Int) async -> CGImage? {
        await Task.detached(priority: .utility) {
            guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [localIdentifier], options: nil).firstObject else {
                return nil
            }
            return requestImage(for: asset, maxPixelSize: maxPixelSize, allowNetwork: true)
        }.value
    }

    /// Blocks until PhotoKit answers; call it off the main thread.
    static func requestImage(for asset: PHAsset, maxPixelSize: Int, allowNetwork: Bool) -> CGImage? {
        let options = PHImageRequestOptions()
        options.isSynchronous = true
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .fast
        options.version = .current
        options.isNetworkAccessAllowed = allowNetwork

        let box = ImageBox()
        let side = CGFloat(max(1, maxPixelSize))
        PHImageManager.default().requestImage(
            for: asset,
            targetSize: CGSize(width: side, height: side),
            contentMode: .aspectFit,
            options: options
        ) { image, _ in
            box.image = image?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        }
        return box.image
    }

    /// Carries the synchronous result out of PhotoKit's handler, which runs before
    /// `requestImage` returns.
    private final class ImageBox: @unchecked Sendable {
        var image: CGImage?
    }
}

// MARK: - Access

public enum PhotoLibraryAccess {
    /// *系统设置 → 隐私与安全性 → 照片*.
    public static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Photos")

    /// macOS ends an app that asks for Photos access without a usage description, so it is
    /// never asked then.
    public static var hasUsageDescription: Bool {
        Bundle.main.object(forInfoDictionaryKey: "NSPhotoLibraryUsageDescription") is String
    }

    public static func currentState() -> PhotoLibraryAccessState {
        guard hasUsageDescription else { return .missingUsageDescription }
        return PhotoLibraryAccessState(PHPhotoLibrary.authorizationStatus(for: .readWrite))
    }

    /// Shows the system prompt the first time; afterwards returns the user's earlier answer.
    public static func requestAccess() async -> PhotoLibraryAccessState {
        guard hasUsageDescription else { return .missingUsageDescription }
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        return PhotoLibraryAccessState(status)
    }
}

extension PhotoLibraryAccessState {
    public init(_ status: PHAuthorizationStatus) {
        switch status {
        case .notDetermined: self = .notDetermined
        case .authorized: self = .authorized
        case .limited: self = .limited
        case .denied: self = .denied
        case .restricted: self = .restricted
        @unknown default: self = .denied
        }
    }
}

// MARK: - Deleting

public enum PhotoLibraryDeleter {
    /// `PHPhotosError.userCancelled`, which is also `NSUserCancelledError`.
    static let userCancelledCode = 3072

    /// Asks PhotoKit to delete the library photos among `items`. macOS asks the user to
    /// confirm first; deleted photos go to the *最近删除* album, where they stay for about
    /// 30 days, not to the Trash. Photos no longer in the library are reported as missing.
    public static func delete(_ items: [SimilarPhotoItem]) async -> PhotoLibraryDeleteSummary {
        var sizes: [String: UInt64] = [:]
        for item in items {
            if let assetID = item.libraryAssetID {
                sizes[assetID] = item.sizeBytes
            }
        }
        let requested = items.compactMap(\.libraryAssetID)

        let found = PHAsset.fetchAssets(withLocalIdentifiers: requested, options: nil)
        var foundIDs: [String] = []
        for index in 0..<found.count {
            foundIDs.append(found.object(at: index).localIdentifier)
        }
        let foundSet = Set(foundIDs)
        let missing = requested.filter { !foundSet.contains($0) }

        guard !foundIDs.isEmpty else {
            return PhotoLibraryDeleteSummary(outcome: .deleted, deletedIDs: [], missingIDs: missing, deletedBytes: 0)
        }

        let toDelete = foundIDs
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let assets = PHAsset.fetchAssets(withLocalIdentifiers: toDelete, options: nil)
                PHAssetChangeRequest.deleteAssets(assets)
            }
            let bytes = toDelete.reduce(UInt64(0)) { $0 &+ (sizes[$1] ?? 0) }
            return PhotoLibraryDeleteSummary(outcome: .deleted, deletedIDs: toDelete, missingIDs: missing, deletedBytes: bytes)
        } catch {
            let nsError = error as NSError
            let outcome: PhotoLibraryDeleteSummary.Outcome = nsError.code == userCancelledCode
                ? .cancelled
                : .failed(message: nsError.localizedDescription)
            return PhotoLibraryDeleteSummary(outcome: outcome, deletedIDs: [], missingIDs: missing, deletedBytes: 0)
        }
    }
}
