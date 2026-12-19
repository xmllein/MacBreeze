import CoreKit
import Foundation

public enum LargeFileCategory: String, Sendable, CaseIterable, Hashable {
    case video
    case archive
    case diskImage
    case audio
    case image
    case document
    case other

    public var displayName: String {
        switch self {
        case .video: return String(localized: "视频")
        case .archive: return String(localized: "压缩包")
        case .diskImage: return String(localized: "安装包 / 镜像")
        case .audio: return String(localized: "音频")
        case .image: return String(localized: "图片 / 设计稿")
        case .document: return String(localized: "文档")
        case .other: return String(localized: "其他")
        }
    }

    public var iconName: String {
        switch self {
        case .video: return "film.fill"
        case .archive: return "doc.zipper"
        case .diskImage: return "opticaldiscdrive.fill"
        case .audio: return "waveform"
        case .image: return "photo.fill"
        case .document: return "doc.text.fill"
        case .other: return "doc.fill"
        }
    }

    public static func from(fileExtension ext: String) -> LargeFileCategory {
        switch ext.lowercased() {
        case "mp4", "mov", "mkv", "avi", "wmv", "flv", "webm", "m4v", "ts":
            return .video
        case "zip", "rar", "7z", "tar", "gz", "bz2", "xz", "tgz":
            return .archive
        case "dmg", "pkg", "iso", "img", "ipsw", "xip", "vmdk", "qcow2":
            return .diskImage
        case "mp3", "wav", "flac", "aac", "m4a", "aiff", "ogg":
            return .audio
        case "psd", "ai", "sketch", "fig", "png", "jpg", "jpeg", "tiff", "raw", "cr2", "heic", "webp":
            return .image
        case "pdf", "docx", "pptx", "xlsx", "key", "pages", "numbers", "epub":
            return .document
        default:
            return .other
        }
    }
}

public struct LargeFileItem: Identifiable, Sendable, Equatable, Hashable {
    public let id: String
    public let path: String
    public let name: String
    public let sizeBytes: UInt64
    public let modifiedDate: Date
    public let category: LargeFileCategory
    public var isSelected: Bool

    public init(
        path: String,
        name: String? = nil,
        sizeBytes: UInt64,
        modifiedDate: Date,
        category: LargeFileCategory? = nil,
        isSelected: Bool = false
    ) {
        self.id = path
        self.path = path
        let fileName = name ?? (path as NSString).lastPathComponent
        self.name = fileName
        self.sizeBytes = sizeBytes
        self.modifiedDate = modifiedDate
        let ext = (fileName as NSString).pathExtension
        self.category = category ?? LargeFileCategory.from(fileExtension: ext)
        self.isSelected = isSelected
    }
}

public struct LargeFileScanProgress: Sendable {
    public let currentPath: String
    public let scannedFiles: Int
    public let items: [LargeFileItem]
    public let isFinished: Bool
    /// Files found so far at or above the size threshold, reported while the scan runs
    /// (`items` is filled only when it finishes).
    public let matchedCount: Int

    public var totalBytes: UInt64 {
        items.reduce(0) { $0 &+ $1.sizeBytes }
    }

    public init(
        currentPath: String,
        scannedFiles: Int,
        items: [LargeFileItem],
        isFinished: Bool,
        matchedCount: Int = 0
    ) {
        self.currentPath = currentPath
        self.scannedFiles = scannedFiles
        self.items = items
        self.isFinished = isFinished
        self.matchedCount = matchedCount
    }
}

public struct LargeFileCleanSummary: Sendable, Equatable {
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
