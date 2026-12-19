import CoreKit
import Foundation

public enum SimilaritySensitivity: String, CaseIterable, Identifiable, Sendable {
    case strict
    case balanced
    case loose

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .strict: return "严格 (几乎相同)"
        case .balanced: return "标准 (推荐)"
        case .loose: return "宽松 (连拍/构图相近)"
        }
    }

    public var maxHammingDistance: Int {
        switch self {
        case .strict: return 5
        case .balanced: return 10
        case .loose: return 14
        }
    }
}

/// Where the photos of a scan come from.
public enum SimilarPhotoScanSource: String, CaseIterable, Identifiable, Sendable {
    /// Image files in folders (Pictures, Desktop, Downloads or a folder the user picks).
    case folders
    /// The library of the *照片* app, read through PhotoKit.
    case photoLibrary

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .folders: return "文件夹"
        case .photoLibrary: return "「照片」图库"
        }
    }
}

/// Where one photo lives: a file on disk, or an asset in the *照片* app's library.
public enum SimilarPhotoOrigin: Sendable, Equatable, Hashable {
    case file
    case photoLibrary(localIdentifier: String)
}

public struct SimilarPhotoItem: Identifiable, Sendable, Equatable {
    public let id: String
    /// The file's path. For a library asset this is not a file path but
    /// `photos-library://<localIdentifier>`, a stable key that no file lookup will find.
    public let path: String
    public let fileName: String
    public let origin: SimilarPhotoOrigin
    public let sizeBytes: UInt64
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let sharpnessScore: Double
    public let dHash: UInt64
    public let modifiedDate: Date
    public var isRecommendedKeep: Bool
    public var isSelected: Bool

    public init(
        path: String,
        sizeBytes: UInt64,
        pixelWidth: Int,
        pixelHeight: Int,
        sharpnessScore: Double,
        dHash: UInt64,
        modifiedDate: Date,
        isRecommendedKeep: Bool = false,
        isSelected: Bool = false
    ) {
        self.id = path
        self.path = path
        self.fileName = (path as NSString).lastPathComponent
        self.origin = .file
        self.sizeBytes = sizeBytes
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.sharpnessScore = sharpnessScore
        self.dHash = dHash
        self.modifiedDate = modifiedDate
        self.isRecommendedKeep = isRecommendedKeep
        self.isSelected = isSelected
    }

    /// A photo from the *照片* app's library. `sizeBytes` is the size of its original
    /// (0 when PhotoKit does not report it) and `modifiedDate` is when it was taken.
    public init(
        libraryAssetID: String,
        fileName: String,
        sizeBytes: UInt64,
        pixelWidth: Int,
        pixelHeight: Int,
        sharpnessScore: Double,
        dHash: UInt64,
        creationDate: Date,
        isRecommendedKeep: Bool = false,
        isSelected: Bool = false
    ) {
        let key = Self.libraryPathPrefix + libraryAssetID
        self.id = key
        self.path = key
        self.fileName = fileName.isEmpty ? "照片" : fileName
        self.origin = .photoLibrary(localIdentifier: libraryAssetID)
        self.sizeBytes = sizeBytes
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.sharpnessScore = sharpnessScore
        self.dHash = dHash
        self.modifiedDate = creationDate
        self.isRecommendedKeep = isRecommendedKeep
        self.isSelected = isSelected
    }

    public static let libraryPathPrefix = "photos-library://"

    /// The PhotoKit local identifier, for a photo from the *照片* app's library.
    public var libraryAssetID: String? {
        if case let .photoLibrary(localIdentifier) = origin { return localIdentifier }
        return nil
    }

    public var isLibraryAsset: Bool { libraryAssetID != nil }

    public var resolutionText: String {
        guard pixelWidth > 0, pixelHeight > 0 else { return "未知尺寸" }
        return "\(pixelWidth) × \(pixelHeight)"
    }

    public var pixelCount: Int {
        pixelWidth * pixelHeight
    }
}

public struct SimilarPhotoGroup: Identifiable, Sendable, Equatable {
    public let id: String
    public let similarityPercent: Int
    public var photos: [SimilarPhotoItem]

    public init(id: String, similarityPercent: Int, photos: [SimilarPhotoItem]) {
        self.id = id
        self.similarityPercent = similarityPercent
        self.photos = photos
    }

    public var reclaimableBytes: UInt64 {
        photos.filter { !$0.isRecommendedKeep }.reduce(0) { $0 &+ $1.sizeBytes }
    }

    public var selectedBytes: UInt64 {
        photos.filter(\.isSelected).reduce(0) { $0 &+ $1.sizeBytes }
    }

    public var selectedCount: Int {
        photos.filter(\.isSelected).count
    }

    /// Selects the sharpest, highest-resolution photo to keep and marks the rest for cleanup.
    public mutating func selectBestShotToKeep() {
        guard photos.count > 1 else {
            for idx in photos.indices {
                photos[idx].isRecommendedKeep = true
                photos[idx].isSelected = false
            }
            return
        }

        let bestIdx = photos.indices.max { lhs, rhs in
            let a = photos[lhs]
            let b = photos[rhs]
            let scoreA = Double(a.pixelCount) * (1.0 + min(a.sharpnessScore, 2000.0) / 500.0)
            let scoreB = Double(b.pixelCount) * (1.0 + min(b.sharpnessScore, 2000.0) / 500.0)
            if abs(scoreA - scoreB) > 1.0 {
                return scoreA < scoreB
            }
            if a.sizeBytes != b.sizeBytes {
                return a.sizeBytes < b.sizeBytes
            }
            return a.modifiedDate < b.modifiedDate
        } ?? 0

        for idx in photos.indices {
            let keep = (idx == bestIdx)
            photos[idx].isRecommendedKeep = keep
            photos[idx].isSelected = !keep
        }
    }
}

public struct SimilarPhotoScanProgress: Sendable {
    public let currentPath: String
    public let scannedPhotos: Int
    public let totalCandidates: Int
    public let groups: [SimilarPhotoGroup]
    public let isFinished: Bool

    public init(
        currentPath: String,
        scannedPhotos: Int,
        totalCandidates: Int,
        groups: [SimilarPhotoGroup],
        isFinished: Bool
    ) {
        self.currentPath = currentPath
        self.scannedPhotos = scannedPhotos
        self.totalCandidates = totalCandidates
        self.groups = groups
        self.isFinished = isFinished
    }
}

public struct SimilarPhotoTrashSummary: Sendable {
    public let removedCount: Int
    public let freedBytes: UInt64
    public let failedPaths: [String]
    /// Where each removed item now sits in the Trash, so it can be put back.
    public let trashedItems: [TrashedItem]

    public init(removedCount: Int, freedBytes: UInt64, failedPaths: [String], trashedItems: [TrashedItem] = []) {
        self.removedCount = removedCount
        self.freedBytes = freedBytes
        self.failedPaths = failedPaths
        self.trashedItems = trashedItems
    }
}

/// The result of asking PhotoKit to delete library photos. Deleted photos go to the
/// *最近删除* album of the *照片* app, not to the Trash.
/// Whether MacBreeze may read the *照片* app's library.
public enum PhotoLibraryAccessState: Sendable, Equatable {
    /// Not asked yet; asking shows the system prompt.
    case notDetermined
    case authorized
    /// The user allowed some photos only; only those are compared.
    case limited
    /// The user said no; only System Settings can change that.
    case denied
    /// Access is blocked by a profile or parental controls.
    case restricted
    /// The running app has no `NSPhotoLibraryUsageDescription`, so macOS would end it on
    /// asking (for example when run straight from `.build` instead of the app bundle).
    case missingUsageDescription

    public var canRead: Bool {
        self == .authorized || self == .limited
    }
}

public struct PhotoLibraryDeleteSummary: Sendable, Equatable {
    public enum Outcome: Sendable, Equatable {
        /// The photos were moved to *最近删除*.
        case deleted
        /// The user said no in the system confirmation; nothing changed.
        case cancelled
        /// PhotoKit refused; nothing changed.
        case failed(message: String)
    }

    public let outcome: Outcome
    /// Local identifiers that were moved to *最近删除*.
    public let deletedIDs: [String]
    /// Local identifiers no longer in the library when the deletion was asked for.
    public let missingIDs: [String]
    /// The original sizes of the deleted photos, as far as PhotoKit reported them.
    public let deletedBytes: UInt64

    public init(outcome: Outcome, deletedIDs: [String], missingIDs: [String], deletedBytes: UInt64) {
        self.outcome = outcome
        self.deletedIDs = deletedIDs
        self.missingIDs = missingIDs
        self.deletedBytes = deletedBytes
    }
}
