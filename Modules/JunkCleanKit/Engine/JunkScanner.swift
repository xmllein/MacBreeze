import CoreKit
import Foundation

/// Asynchronous streaming junk scanner that reports live paths and rule results without hogging RAM.
///
/// Rules are independent of each other, so several are walked at once (bounded by
/// `ScanConcurrency.width`). Results still arrive in rule order, and progress updates are
/// limited to a few per second, so the interface sees the same stream as before, sooner.
public struct JunkScanner: Sendable {
    public init() {}

    private struct Tally: Sendable {
        var completedRules = 0
        var accumulatedBytes: UInt64 = 0
    }

    public func scan(rules: [CleanerRule]) -> AsyncStream<ScanProgressUpdate> {
        AsyncStream { continuation in
            let task = Task.detached(priority: .userInitiated) {
                let total = rules.count
                let tally = LockedValue(Tally())
                let throttle = ProgressThrottle(interval: 0.05)

                let reportPath: @Sendable (String) -> Void = { path in
                    guard throttle.shouldEmit() else { return }
                    let snapshot = tally.withLock { $0 }
                    continuation.yield(ScanProgressUpdate(
                        completedRules: snapshot.completedRules,
                        totalRules: total,
                        currentPath: path,
                        accumulatedBytes: snapshot.accumulatedBytes,
                        latestResult: nil
                    ))
                }

                await withTaskGroup(of: (Int, RuleScanResult).self) { group in
                    let width = ScanConcurrency.width(for: total)
                    var nextToStart = 0
                    var nextToEmit = 0
                    var finishedOutOfOrder: [Int: RuleScanResult] = [:]

                    while nextToStart < min(width, total) {
                        let index = nextToStart
                        let rule = rules[index]
                        group.addTask { (index, Self.scanRule(rule, reportPath: reportPath)) }
                        nextToStart += 1
                    }

                    while let finished = await group.next() {
                        // A cancelled rule may have stopped part way; never pass its count on.
                        if Task.isCancelled {
                            group.cancelAll()
                            continue
                        }

                        let (index, result) = finished
                        let snapshot = tally.withLock { (state: inout Tally) -> Tally in
                            state.completedRules += 1
                            state.accumulatedBytes &+= result.totalBytes
                            return state
                        }

                        finishedOutOfOrder[index] = result
                        var emitted = false
                        while let ready = finishedOutOfOrder.removeValue(forKey: nextToEmit) {
                            continuation.yield(ScanProgressUpdate(
                                completedRules: snapshot.completedRules,
                                totalRules: total,
                                currentPath: ready.rule.displayName,
                                accumulatedBytes: snapshot.accumulatedBytes,
                                latestResult: ready
                            ))
                            nextToEmit += 1
                            emitted = true
                        }
                        if !emitted {
                            continuation.yield(ScanProgressUpdate(
                                completedRules: snapshot.completedRules,
                                totalRules: total,
                                currentPath: result.rule.displayName,
                                accumulatedBytes: snapshot.accumulatedBytes,
                                latestResult: nil
                            ))
                        }

                        if nextToStart < total {
                            let nextIndex = nextToStart
                            let rule = rules[nextIndex]
                            group.addTask { (nextIndex, Self.scanRule(rule, reportPath: reportPath)) }
                            nextToStart += 1
                        }
                    }
                }

                continuation.finish()
            }

            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    /// Walks every path of one rule and sums what it finds.
    static func scanRule(_ rule: CleanerRule, reportPath: @escaping @Sendable (String) -> Void) -> RuleScanResult {
        var ruleBytes: UInt64 = 0
        var ruleFiles = 0
        var allTopEntries: [ScannedEntry] = []

        let excludes = Set(rule.excludeSubpaths ?? [])
        let onlyExts = rule.onlyExtensions.map { Set($0.map { $0.lowercased() }) }
        let uniquePaths = deduplicateExpandedPaths(rule.paths.map { PathSafetyGuard.expandPath($0) })

        for expanded in uniquePaths {
            if Task.isCancelled { break }
            reportPath(expanded)

            let summary = FastDirectoryWalker.scanDirectory(
                at: expanded,
                excludeSubpaths: excludes,
                onlyExtensions: onlyExts,
                maxTopEntries: 40,
                cancellable: true,
                onSamplePath: reportPath
            )

            ruleBytes &+= summary.totalBytes
            ruleFiles += summary.fileCount
            allTopEntries.append(contentsOf: summary.topEntries)
        }

        let sortedEntries = allTopEntries
            .sorted { $0.sizeBytes > $1.sizeBytes }
            .prefix(50)
            .map { $0 }

        return RuleScanResult(
            rule: rule,
            totalBytes: ruleBytes,
            fileCount: ruleFiles,
            topEntries: sortedEntries
        )
    }

    private struct EstimateWalk: Sendable {
        let path: String
        let excludes: Set<String>
        let onlyExtensions: Set<String>?
    }

    /// Quick estimate used by MenuBarAgent Popover (only scans fast recommended non-root caches).
    /// Which paths to walk depends only on the paths themselves, so the walks are planned first
    /// and then run in parallel.
    public func quickEstimateBytes(rules: [CleanerRule]) async -> UInt64 {
        let fastRules = rules.filter { $0.riskLevel == .recommended && !$0.requiresRoot }
        var scannedRoots: [(root: String, excludes: Set<String>)] = []
        var walks: [EstimateWalk] = []

        for rule in fastRules {
            let excludes = Set(rule.excludeSubpaths ?? [])
            let onlyExts = rule.onlyExtensions.map { Set($0.map { $0.lowercased() }) }
            let uniquePaths = Self.deduplicateExpandedPaths(rule.paths.map { PathSafetyGuard.expandPath($0) })

            for expanded in uniquePaths {
                if Self.isAlreadyCovered(path: expanded, by: scannedRoots) {
                    continue
                }
                walks.append(EstimateWalk(path: expanded, excludes: excludes, onlyExtensions: onlyExts))
                if onlyExts == nil || onlyExts?.isEmpty == true {
                    scannedRoots.append((root: Self.normalizePath(expanded), excludes: excludes))
                }
            }
        }

        let plannedWalks = walks
        return await Task.detached(priority: .utility) {
            let sizes = await ScanConcurrency.orderedMap(plannedWalks) { walk in
                FastDirectoryWalker.scanDirectory(
                    at: walk.path,
                    excludeSubpaths: walk.excludes,
                    onlyExtensions: walk.onlyExtensions,
                    maxTopEntries: 0
                ).totalBytes
            }
            return sizes.reduce(UInt64(0)) { $0 &+ ($1 ?? 0) }
        }.value
    }

    static func normalizePath(_ path: String) -> String {
        guard path.count > 1, path.hasSuffix("/") else { return path }
        return String(path.dropLast())
    }

    /// Removes duplicate or nested child paths within the same rule so subdirectories are never double-counted.
    static func deduplicateExpandedPaths(_ paths: [String]) -> [String] {
        let normalized = paths.map(normalizePath).sorted { $0.count < $1.count }
        var kept: [String] = []
        for path in normalized {
            let isNested = kept.contains { parent in
                path == parent || path.hasPrefix(parent + "/")
            }
            if !isNested {
                kept.append(path)
            }
        }
        return kept
    }

    /// Returns true if `path` is already covered by a previously scanned ancestor that did not exclude it.
    static func isAlreadyCovered(path: String, by scannedRoots: [(root: String, excludes: Set<String>)]) -> Bool {
        let norm = normalizePath(path)
        for entry in scannedRoots {
            if norm == entry.root {
                return true
            }
            let prefix = entry.root + "/"
            guard norm.hasPrefix(prefix) else { continue }
            let rel = String(norm.dropFirst(prefix.count))
            // Check if any path component prefix of `rel` was excluded by the ancestor rule
            let excludedByAncestor = entry.excludes.contains { ex in
                rel == ex || rel.hasPrefix(ex + "/")
            }
            if !excludedByAncestor {
                return true
            }
        }
        return false
    }
}
