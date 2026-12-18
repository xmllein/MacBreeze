import CoreKit
import Foundation

public enum JunkCategory: String, Codable, CaseIterable, Sendable {
    case system
    case application
    case browser

    public var displayName: String {
        switch self {
        case .system: return "系统垃圾"
        case .application: return "应用垃圾"
        case .browser: return "上网垃圾"
        }
    }
}

public enum RiskLevel: String, Codable, Sendable {
    case recommended
    case cautious

    public var badgeText: String {
        switch self {
        case .recommended: return "建议清理"
        case .cautious: return "谨慎清理"
        }
    }

    public var defaultSelected: Bool {
        self == .recommended
    }
}

public struct CleanerRule: Codable, Identifiable, Sendable {
    public let id: String
    public let category: JunkCategory
    public let name: String
    public let description: String
    public let riskLevel: RiskLevel
    public let requiresRoot: Bool
    public let paths: [String]
    public let excludeSubpaths: [String]?
    public let onlyExtensions: [String]?

    public init(
        id: String,
        category: JunkCategory,
        name: String,
        description: String,
        riskLevel: RiskLevel,
        requiresRoot: Bool,
        paths: [String],
        excludeSubpaths: [String]? = nil,
        onlyExtensions: [String]? = nil
    ) {
        self.id = id
        self.category = category
        self.name = name
        self.description = description
        self.riskLevel = riskLevel
        self.requiresRoot = requiresRoot
        self.paths = paths
        self.excludeSubpaths = excludeSubpaths
        self.onlyExtensions = onlyExtensions
    }
}

public struct RuleManifest: Codable, Sendable {
    public let version: String
    public let rules: [CleanerRule]
}

public struct RuleScanResult: Identifiable, Sendable, Equatable {
    public let id: String
    public let rule: CleanerRule
    public let totalBytes: UInt64
    public let fileCount: Int
    public let topEntries: [ScannedEntry]
    public var isSelected: Bool

    public init(rule: CleanerRule, totalBytes: UInt64, fileCount: Int, topEntries: [ScannedEntry]) {
        self.id = rule.id
        self.rule = rule
        self.totalBytes = totalBytes
        self.fileCount = fileCount
        self.topEntries = topEntries
        self.isSelected = rule.riskLevel.defaultSelected && totalBytes > 0
    }

    public static func == (lhs: RuleScanResult, rhs: RuleScanResult) -> Bool {
        lhs.id == rhs.id &&
        lhs.totalBytes == rhs.totalBytes &&
        lhs.fileCount == rhs.fileCount &&
        lhs.isSelected == rhs.isSelected
    }
}

public struct ScanProgressUpdate: Sendable {
    public let completedRules: Int
    public let totalRules: Int
    public let currentPath: String
    public let accumulatedBytes: UInt64
    public let latestResult: RuleScanResult?
}

public struct CleanSummary: Sendable {
    public let freedBytes: UInt64
    public let removedCount: Int
    public let skippedCount: Int
    public let errors: [String]
    public let isDryRun: Bool
    /// System-level items were selected but the privileged helper could not remove them
    /// (usually because it is not installed or not allowed yet).
    public let privilegedUnavailable: Bool
    /// Paths of user-level items that could not be removed, for display.
    public let failedPaths: [String]

    public init(
        freedBytes: UInt64,
        removedCount: Int,
        skippedCount: Int,
        errors: [String],
        isDryRun: Bool = false,
        privilegedUnavailable: Bool = false,
        failedPaths: [String] = []
    ) {
        self.freedBytes = freedBytes
        self.removedCount = removedCount
        self.skippedCount = skippedCount
        self.errors = errors
        self.isDryRun = isDryRun
        self.privilegedUnavailable = privilegedUnavailable
        self.failedPaths = failedPaths
    }
}
