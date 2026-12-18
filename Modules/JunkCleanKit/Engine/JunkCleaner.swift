import CoreKit
import Foundation
import XPCKit

/// Safe file cleaner that removes user-level items directly and delegates root-level items to PrivilegedHelper via XPC.
public struct JunkCleaner: Sendable {
    private let helperClient = PrivilegedHelperClient()

    public init() {}

    public func clean(results: [RuleScanResult], dryRun: Bool = false) async -> CleanSummary {
        var freedBytes: UInt64 = 0
        var removedCount = 0
        var skippedCount = 0
        var errors: [String] = []
        var failedPaths: [String] = []
        var privilegedUnavailable = false

        var privilegedPaths: [String] = []

        for result in results where result.isSelected && result.totalBytes > 0 {
            // `topEntries` is a capped, top-level summary for display only. Deletion targets are
            // recomputed from the rule so `onlyExtensions` and nested `excludeSubpaths` are honored
            // and every counted file is covered.
            let targets = Self.deletionTargets(for: result.rule)

            if result.rule.requiresRoot {
                privilegedPaths.append(contentsOf: targets.map(\.path))
                continue
            }

            for entry in targets {
                // Rules can overlap; a target may already be gone with an earlier one.
                var st = stat()
                guard lstat(entry.path, &st) == 0 else { continue }

                guard PathSafetyGuard.isSafeUserPath(entry.path) else {
                    skippedCount += 1
                    continue
                }
                if dryRun {
                    freedBytes &+= entry.sizeBytes
                    removedCount += 1
                    continue
                }
                do {
                    try FileManager.default.removeItem(atPath: entry.path)
                    freedBytes &+= entry.sizeBytes
                    removedCount += 1
                } catch {
                    skippedCount += 1
                    errors.append("\(entry.path): \(error.localizedDescription)")
                    failedPaths.append(entry.path)
                }
            }
        }

        if !privilegedPaths.isEmpty {
            let safePrivPaths = privilegedPaths.filter { PathSafetyGuard.isSafePrivilegedPath($0) }
            if !safePrivPaths.isEmpty {
                if dryRun {
                    removedCount += safePrivPaths.count
                } else {
                    do {
                        let bytes = try await helperClient.removePrivilegedPaths(safePrivPaths)
                        freedBytes &+= UInt64(max(0, bytes))
                        removedCount += safePrivPaths.count
                    } catch {
                        skippedCount += safePrivPaths.count
                        errors.append("特权清理未就绪: \(error.localizedDescription)")
                        privilegedUnavailable = true
                    }
                }
            }
        }

        return CleanSummary(
            freedBytes: freedBytes,
            removedCount: removedCount,
            skippedCount: skippedCount,
            errors: errors,
            isDryRun: dryRun,
            privilegedUnavailable: privilegedUnavailable,
            failedPaths: failedPaths
        )
    }

    /// Exact set of paths to remove for `rule`, mirroring what `JunkScanner` counted.
    static func deletionTargets(for rule: CleanerRule) -> [ScannedEntry] {
        let excludes = Set(rule.excludeSubpaths ?? [])
        let onlyExts = rule.onlyExtensions.map { Set($0.map { $0.lowercased() }) }
        let roots = JunkScanner.deduplicateExpandedPaths(rule.paths.map { PathSafetyGuard.expandPath($0) })
        return roots.flatMap { root in
            FastDirectoryWalker.deletionTargets(at: root, excludeSubpaths: excludes, onlyExtensions: onlyExts)
        }
    }

    public static func isSafeToDelete(path: String) -> Bool {
        PathSafetyGuard.isSafeUserPath(path)
    }

    public static func isSafePrivilegedPath(_ path: String) -> Bool {
        PathSafetyGuard.isSafePrivilegedPath(path)
    }
}
