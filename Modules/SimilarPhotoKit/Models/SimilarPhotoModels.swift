import CoreKit
import Foundation

public enum SimilaritySensitivity: String, CaseIterable, Identifiable, Sendable {
    case strict
    case balanced
    case loose

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .strict: return String(localized: "严格 (几乎相同)")
        case .balanced: return String(localized: "标准 (推荐)")
        case .loose: return String(localized: "宽松 (连拍/构图相近)")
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

public struct SimilarPhotoItem: Identifiable, Sendable, Equatable {
    public let id: String
    public let path: String
    public let fileName: String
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
        self.sizeBytes = sizeBytes
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.sharpnessScore = sharpnessScore
        self.dHash = dHash
        self.modifiedDate = modifiedDate
        self.isRecommendedKeep = isRecommendedKeep
        self.isSelected = isSelected
    }

    public var resolutionText: String {
        guard pixelWidth > 0, pixelHeight > 0 else { return String(localized: "未知尺寸") }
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
