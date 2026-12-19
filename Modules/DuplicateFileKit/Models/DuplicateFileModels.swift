import CoreKit
import Foundation

public enum DuplicateKeepStrategy: String, CaseIterable, Identifiable, Sendable {
    case keepNewest
    case keepOldest
    case keepShortestPath

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .keepNewest: return String(localized: "保留最新修改")
        case .keepOldest: return String(localized: "保留最早创建")
        case .keepShortestPath: return String(localized: "保留最短路径")
        }
    }
}

public struct DuplicateFileItem: Identifiable, Sendable, Equatable {
    public let id: String
    public let path: String
    public let fileName: String
    public let directoryPath: String
    public let sizeBytes: UInt64
    public let modifiedDate: Date
    public var isSelected: Bool

    public init(
        path: String,
        sizeBytes: UInt64,
        modifiedDate: Date,
        isSelected: Bool = false
    ) {
        self.id = path
        self.path = path
        self.fileName = (path as NSString).lastPathComponent
        self.directoryPath = (path as NSString).deletingLastPathComponent
        self.sizeBytes = sizeBytes
        self.modifiedDate = modifiedDate
        self.isSelected = isSelected
    }
}

public struct DuplicateGroup: Identifiable, Sendable, Equatable {
    public let id: String
    public let sha256: String
    public let fileSizeBytes: UInt64
    public var files: [DuplicateFileItem]

    public init(sha256: String, fileSizeBytes: UInt64, files: [DuplicateFileItem]) {
        self.id = sha256
        self.sha256 = sha256
        self.fileSizeBytes = fileSizeBytes
        self.files = files
    }

    public var displayName: String {
        files.first?.fileName ?? String(localized: "重复文件")
    }

    public var redundantCount: Int {
        max(0, files.count - 1)
    }

    public var reclaimableBytes: UInt64 {
        UInt64(redundantCount) &* fileSizeBytes
    }

    public var selectedBytes: UInt64 {
        files.filter(\.isSelected).reduce(0) { $0 &+ $1.sizeBytes }
    }

    public var selectedCount: Int {
        files.filter(\.isSelected).count
    }

    /// Applies the chosen keep strategy while guaranteeing at least 1 file stays unselected.
    public mutating func applyKeepStrategy(_ strategy: DuplicateKeepStrategy) {
        guard files.count > 1 else {
            for idx in files.indices { files[idx].isSelected = false }
            return
        }

        let keepIndex: Int
        switch strategy {
        case .keepNewest:
            keepIndex = files.indices.max { lhs, rhs in
                if files[lhs].modifiedDate == files[rhs].modifiedDate {
                    return files[lhs].path.count > files[rhs].path.count
                }
                return files[lhs].modifiedDate < files[rhs].modifiedDate
            } ?? 0
        case .keepOldest:
            keepIndex = files.indices.min { lhs, rhs in
                if files[lhs].modifiedDate == files[rhs].modifiedDate {
                    return files[lhs].path.count < files[rhs].path.count
                }
                return files[lhs].modifiedDate < files[rhs].modifiedDate
            } ?? 0
        case .keepShortestPath:
            keepIndex = files.indices.min { lhs, rhs in
                if files[lhs].path.count == files[rhs].path.count {
                    return files[lhs].modifiedDate > files[rhs].modifiedDate
                }
                return files[lhs].path.count < files[rhs].path.count
            } ?? 0
        }

        for idx in files.indices {
            files[idx].isSelected = (idx != keepIndex)
        }
    }
}

public enum DuplicateScanStage: String, Sendable {
    case walking = "遍历文件目录"
    case partialHash = "快速抽样比对"
    case fullHash = "精准内容校验"
    case finished = "扫描完成"

    /// The stage name shown in the interface, in the user's language.
    public var title: String {
        switch self {
        case .walking: return String(localized: "遍历文件目录")
        case .partialHash: return String(localized: "快速抽样比对")
        case .fullHash: return String(localized: "精准内容校验")
        case .finished: return String(localized: "扫描完成")
        }
    }
}

public struct DuplicateScanProgress: Sendable {
    public let stage: DuplicateScanStage
    public let currentPath: String
    public let scannedFiles: Int
    public let candidateGroups: Int
    public let groups: [DuplicateGroup]
    public let isFinished: Bool

    public init(
        stage: DuplicateScanStage,
        currentPath: String,
        scannedFiles: Int,
        candidateGroups: Int,
        groups: [DuplicateGroup],
        isFinished: Bool
    ) {
        self.stage = stage
        self.currentPath = currentPath
        self.scannedFiles = scannedFiles
        self.candidateGroups = candidateGroups
        self.groups = groups
        self.isFinished = isFinished
    }
}

public struct DuplicateTrashSummary: Sendable {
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
