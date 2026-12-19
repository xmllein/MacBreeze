import CoreKit
import Foundation
import XPCKit

/// Safe file cleaner that removes user-level items directly and delegates root-level items to PrivilegedHelper via XPC.
public struct JunkCleaner: Sendable {
    private let helperClient = PrivilegedHelperClient()

    public init() {}

    /// Removes what the selected results matched.
    ///
    /// - Parameters:
    ///   - excludedPaths: items the user chose to keep, as returned by `itemsToRemove(for:)`.
    ///     They are left in place even though their rule is selected.
    ///   - onProgress: called while targets are collected and after each item is handled.
    ///
    /// Cancelling the calling task stops before the next item. Items already removed stay
    /// removed; the rest, including any system-level items, are left alone and counted in
    /// `CleanSummary.notAttemptedCount`.
    public func clean(
        results: [RuleScanResult],
        excludedPaths: Set<String> = [],
        dryRun: Bool = false,
        onProgress: (@Sendable (CleanProgress) -> Void)? = nil
    ) async -> CleanSummary {
        var freedBytes: UInt64 = 0
        var removedCount = 0
        var skippedCount = 0
        var errors: [String] = []
        var failedPaths: [String] = []
        var privilegedUnavailable = false

        var userTargets: [ScannedEntry] = []
        var privilegedPaths: [String] = []

        for result in results where result.isSelected && result.totalBytes > 0 {
            if Task.isCancelled { break }
            onProgress?(CleanProgress(phase: .preparing, completed: 0, total: 0, currentItem: result.rule.displayName, freedBytes: 0))

            // `topEntries` is a capped, top-level summary for display only. Deletion targets are
            // recomputed from the rule so `onlyExtensions` and nested `excludeSubpaths` are honored
            // and every counted file is covered.
            let targets = Self.deletionTargets(for: result.rule).filter { !excludedPaths.contains($0.path) }

            if result.rule.requiresRoot {
                privilegedPaths.append(contentsOf: targets.map(\.path))
            } else {
                userTargets.append(contentsOf: targets)
            }
        }

        // Rules can overlap: two rules may list the same item, or one a folder and the other
        // something inside it. Remove each item once through its outermost folder, and never
        // remove a folder that holds something the user chose to keep.
        let outer = Self.outermostTargets(userTargets, protecting: excludedPaths)
        userTargets = outer.targets
        skippedCount += outer.protectedCount
        let unprotectedPrivileged = privilegedPaths.filter { !Self.containsKeptItem($0, excludedPaths) }
        skippedCount += privilegedPaths.count - unprotectedPrivileged.count
        privilegedPaths = unprotectedPrivileged

        let total = userTargets.count + privilegedPaths.count
        var completed = 0

        if Task.isCancelled {
            return Self.cancelledSummary(notAttempted: total, errors: errors, isDryRun: dryRun)
        }

        for entry in userTargets {
            if Task.isCancelled {
                return CleanSummary(
                    freedBytes: freedBytes,
                    removedCount: removedCount,
                    skippedCount: skippedCount,
                    errors: errors,
                    isDryRun: dryRun,
                    failedPaths: failedPaths,
                    wasCancelled: true,
                    notAttemptedCount: total - completed
                )
            }
            defer {
                completed += 1
                onProgress?(CleanProgress(phase: .removing, completed: completed, total: total, currentItem: entry.path, freedBytes: freedBytes))
            }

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
                // A folder can fail part-way: what was removed before the error is gone, so count it.
                let remaining = FastDirectoryWalker.scanDirectory(at: entry.path, maxTopEntries: 0).totalBytes
                if entry.sizeBytes > remaining {
                    freedBytes &+= entry.sizeBytes - remaining
                }
                skippedCount += 1
                errors.append("\(entry.path): \(error.localizedDescription)")
                failedPaths.append(entry.path)
            }
        }

        if !privilegedPaths.isEmpty {
            if Task.isCancelled {
                return CleanSummary(
                    freedBytes: freedBytes,
                    removedCount: removedCount,
                    skippedCount: skippedCount,
                    errors: errors,
                    isDryRun: dryRun,
                    failedPaths: failedPaths,
                    wasCancelled: true,
                    notAttemptedCount: privilegedPaths.count
                )
            }
            onProgress?(CleanProgress(phase: .removingSystemItems, completed: completed, total: total, currentItem: "", freedBytes: freedBytes))

            let safePrivPaths = privilegedPaths.filter { PathSafetyGuard.isSafePrivilegedPath($0) }
            skippedCount += privilegedPaths.count - safePrivPaths.count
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
                        errors.append(String(localized: "特权清理未就绪: \(error.localizedDescription)"))
                        privilegedUnavailable = true
                    }
                }
            }
            completed = total
            onProgress?(CleanProgress(phase: .removingSystemItems, completed: completed, total: total, currentItem: "", freedBytes: freedBytes))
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

    private static func cancelledSummary(notAttempted: Int, errors: [String], isDryRun: Bool) -> CleanSummary {
        CleanSummary(
            freedBytes: 0,
            removedCount: 0,
            skippedCount: 0,
            errors: errors,
            isDryRun: isDryRun,
            wasCancelled: true,
            notAttemptedCount: notAttempted
        )
    }

    /// Drops targets inside another target (or listed twice) and folders that contain a kept item.
    static func outermostTargets(
        _ targets: [ScannedEntry],
        protecting excluded: Set<String>
    ) -> (targets: [ScannedEntry], protectedCount: Int) {
        var kept: [ScannedEntry] = []
        var keptPaths = Set<String>()
        var protectedCount = 0
        for entry in targets.sorted(by: { $0.path.count < $1.path.count }) {
            if keptPaths.contains(entry.path) || hasAncestor(of: entry.path, in: keptPaths) {
                continue
            }
            if containsKeptItem(entry.path, excluded) {
                protectedCount += 1
                continue
            }
            kept.append(entry)
            keptPaths.insert(entry.path)
        }
        return (kept, protectedCount)
    }

    /// True when removing `path` would also remove one of the `excluded` items inside it.
    static func containsKeptItem(_ path: String, _ excluded: Set<String>) -> Bool {
        guard !excluded.isEmpty else { return false }
        let prefix = path.hasSuffix("/") ? path : path + "/"
        return excluded.contains { $0.hasPrefix(prefix) }
    }

    private static func hasAncestor(of path: String, in paths: Set<String>) -> Bool {
        guard !paths.isEmpty else { return false }
        var current = (path as NSString).deletingLastPathComponent
        while current.count > 1 {
            if paths.contains(current) { return true }
            current = (current as NSString).deletingLastPathComponent
        }
        return false
    }

    /// Every item a clean of `rule` would remove, largest first. These are the exact units
    /// `clean` deletes, so passing one of their paths in `excludedPaths` keeps exactly that item.
    /// Walks the rule's folders, so call it off the main thread.
    public static func itemsToRemove(for rule: CleanerRule) -> [ScannedEntry] {
        deletionTargets(for: rule).sorted { $0.sizeBytes > $1.sizeBytes }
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
