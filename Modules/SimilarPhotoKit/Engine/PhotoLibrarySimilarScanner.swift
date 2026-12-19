import CoreGraphics
import Foundation

/// One image asset of a photo library, as listed before any image is loaded.
public struct PhotoLibraryAsset: Sendable, Equatable {
    public let localIdentifier: String
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let creationDate: Date
    /// Position in the source's own listing, so the source can find the asset again quickly.
    public let index: Int

    public init(localIdentifier: String, pixelWidth: Int, pixelHeight: Int, creationDate: Date, index: Int) {
        self.localIdentifier = localIdentifier
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.creationDate = creationDate
        self.index = index
    }
}

/// Name and size of an asset, which cost a lookup each, so they are only asked for once the
/// asset turns out to be in a group.
public struct PhotoLibraryResourceInfo: Sendable, Equatable {
    public let fileName: String?
    public let sizeBytes: UInt64?

    public init(fileName: String?, sizeBytes: UInt64?) {
        self.fileName = fileName
        self.sizeBytes = sizeBytes
    }
}

/// Reads a photo library. `PhotoKitLibrarySource` reads the *照片* app's library; tests use
/// their own source with generated images. Every call is made off the main thread.
public protocol PhotoLibrarySource: Sendable {
    /// Lists the image assets to compare. Called once per scan, before any other call.
    func loadAssets() -> [PhotoLibraryAsset]
    /// A small rendering of the asset, at most `maxPixelSize` on its longer side.
    func thumbnail(for asset: PhotoLibraryAsset, maxPixelSize: Int) -> CGImage?
    func resourceInfo(for asset: PhotoLibraryAsset) -> PhotoLibraryResourceInfo?
}

/// Groups similar photos of a photo library with the same 64-bit dHash and sharpness score
/// as `SimilarPhotoScanner` uses for image files.
public final class PhotoLibrarySimilarScanner: Sendable {
    public let source: any PhotoLibrarySource
    public let sensitivity: SimilaritySensitivity

    /// Same thumbnail size as the folder scanner decodes, so both sources hash alike.
    static let thumbnailPixelSize = 128

    /// Shown as the current item while the library is read.
    public static let progressLabel = "「照片」图库"

    public init(source: any PhotoLibrarySource, sensitivity: SimilaritySensitivity = .balanced) {
        self.source = source
        self.sensitivity = sensitivity
    }

    public func scan() -> AsyncStream<SimilarPhotoScanProgress> {
        let source = self.source
        let maxDist = self.sensitivity.maxHammingDistance

        return AsyncStream { continuation in
            let task = Task.detached(priority: .utility) {
                let assets = source.loadAssets()
                let total = assets.count

                var analyzed: [SimilarPhotoItem] = []
                analyzed.reserveCapacity(total)
                var assetsByID: [String: PhotoLibraryAsset] = [:]
                assetsByID.reserveCapacity(total)

                for (index, asset) in assets.enumerated() {
                    if Task.isCancelled { break }
                    let item: SimilarPhotoItem? = autoreleasepool {
                        guard let thumb = source.thumbnail(for: asset, maxPixelSize: Self.thumbnailPixelSize) else {
                            return nil
                        }
                        return Self.analyze(asset, thumbnail: thumb)
                    }
                    if let item {
                        analyzed.append(item)
                        assetsByID[asset.localIdentifier] = asset
                    }
                    if index % 10 == 0 || index == total - 1 {
                        continuation.yield(
                            SimilarPhotoScanProgress(
                                currentPath: Self.progressLabel,
                                scannedPhotos: index + 1,
                                totalCandidates: total,
                                groups: [],
                                isFinished: false
                            )
                        )
                    }
                }

                if Task.isCancelled {
                    continuation.finish()
                    return
                }

                let clustered = SimilarPhotoScanner.clusterPhotos(analyzed, maxHammingDistance: maxDist)
                let groups = Self.addResourceInfo(to: clustered) { assetID in
                    assetsByID[assetID].flatMap { source.resourceInfo(for: $0) }
                }

                continuation.yield(
                    SimilarPhotoScanProgress(
                        currentPath: "",
                        scannedPhotos: total,
                        totalCandidates: total,
                        groups: groups,
                        isFinished: true
                    )
                )
                continuation.finish()
            }

            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    static func analyze(_ asset: PhotoLibraryAsset, thumbnail: CGImage) -> SimilarPhotoItem {
        let (dHash, sharpness) = SimilarPhotoScanner.computePerceptualFingerprint(from: thumbnail)
        return SimilarPhotoItem(
            libraryAssetID: asset.localIdentifier,
            fileName: "",
            sizeBytes: 0,
            pixelWidth: asset.pixelWidth > 0 ? asset.pixelWidth : thumbnail.width,
            pixelHeight: asset.pixelHeight > 0 ? asset.pixelHeight : thumbnail.height,
            sharpnessScore: sharpness,
            dHash: dHash,
            creationDate: asset.creationDate
        )
    }

    /// Fills in the name and size of every grouped photo, then picks the photo to keep again
    /// (size breaks ties) and re-sorts the groups by the space they free.
    static func addResourceInfo(
        to groups: [SimilarPhotoGroup],
        lookup: (String) -> PhotoLibraryResourceInfo?
    ) -> [SimilarPhotoGroup] {
        var result: [SimilarPhotoGroup] = groups.map { group in
            let photos = group.photos.map { photo -> SimilarPhotoItem in
                guard let assetID = photo.libraryAssetID else { return photo }
                let info = lookup(assetID)
                return SimilarPhotoItem(
                    libraryAssetID: assetID,
                    fileName: info?.fileName ?? photo.fileName,
                    sizeBytes: info?.sizeBytes ?? photo.sizeBytes,
                    pixelWidth: photo.pixelWidth,
                    pixelHeight: photo.pixelHeight,
                    sharpnessScore: photo.sharpnessScore,
                    dHash: photo.dHash,
                    creationDate: photo.modifiedDate
                )
            }
            var updated = SimilarPhotoGroup(id: group.id, similarityPercent: group.similarityPercent, photos: photos)
            updated.selectBestShotToKeep()
            return updated
        }
        SimilarPhotoScanner.sortGroups(&result)
        return result
    }
}
