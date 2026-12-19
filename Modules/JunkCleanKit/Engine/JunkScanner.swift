import CoreKit
import Foundation

/// Asynchronous streaming junk scanner that reports live paths and rule results without hogging RAM.
public struct JunkScanner: Sendable {
    public init() {}

    public func scan(rules: [CleanerRule]) -> AsyncStream<ScanProgressUpdate> {
        AsyncStream { continuation in
            let task = Task.detached(priority: .userInitiated) {
                var accumulated: UInt64 = 0
                let total = rules.count

                for (index, rule) in rules.enumerated() {
                    if Task.isCancelled { break }

                    var ruleBytes: UInt64 = 0
                    var ruleFiles = 0
                    var allTopEntries: [ScannedEntry] = []

                    let excludes = Set(rule.excludeSubpaths ?? [])
                    let onlyExts = rule.onlyExtensions.map { Set($0.map { $0.lowercased() }) }
                    let uniquePaths = Self.deduplicateExpandedPaths(rule.paths.map { PathSafetyGuard.expandPath($0) })

                    for expanded in uniquePaths {
                        if Task.isCancelled { break }
                        let currentAccum = accumulated + ruleBytes

                        continuation.yield(ScanProgressUpdate(
                            completedRules: index,
                            totalRules: total,
                            currentPath: expanded,
                            accumulatedBytes: currentAccum,
                            latestResult: nil
                        ))

                        let summary = FastDirectoryWalker.scanDirectory(
                            at: expanded,
                            excludeSubpaths: excludes,
                            onlyExtensions: onlyExts,
                            maxTopEntries: 40,
                            onSamplePath: { sampledPath in
                                continuation.yield(ScanProgressUpdate(
                                    completedRules: index,
                                    totalRules: total,
                                    currentPath: sampledPath,
                                    accumulatedBytes: currentAccum,
                                    latestResult: nil
                                ))
                            }
                        )

                        ruleBytes &+= summary.totalBytes
                        ruleFiles += summary.fileCount
                        allTopEntries.append(contentsOf: summary.topEntries)
                    }

                    accumulated &+= ruleBytes
                    let sortedEntries = allTopEntries
                        .sorted { $0.sizeBytes > $1.sizeBytes }
                        .prefix(50)
                        .map { $0 }

                    let result = RuleScanResult(
                        rule: rule,
                        totalBytes: ruleBytes,
                        fileCount: ruleFiles,
                        topEntries: sortedEntries
                    )

                    continuation.yield(ScanProgressUpdate(
                        completedRules: index + 1,
                        totalRules: total,
                        currentPath: rule.displayName,
                        accumulatedBytes: accumulated,
                        latestResult: result
                    ))
                }

                continuation.finish()
            }

            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    /// Quick estimate used by MenuBarAgent Popover (only scans fast recommended non-root caches).
    public func quickEstimateBytes(rules: [CleanerRule]) async -> UInt64 {
        let fastRules = rules.filter { $0.riskLevel == .recommended && !$0.requiresRoot }
        return await Task.detached(priority: .utility) {
            var scannedRoots: [(root: String, excludes: Set<String>)] = []
            var total: UInt64 = 0

            for rule in fastRules {
                let excludes = Set(rule.excludeSubpaths ?? [])
                let onlyExts = rule.onlyExtensions.map { Set($0.map { $0.lowercased() }) }
                let uniquePaths = Self.deduplicateExpandedPaths(rule.paths.map { PathSafetyGuard.expandPath($0) })

                for expanded in uniquePaths {
                    if Self.isAlreadyCovered(path: expanded, by: scannedRoots) {
                        continue
                    }
                    let summary = FastDirectoryWalker.scanDirectory(
                        at: expanded,
                        excludeSubpaths: excludes,
                        onlyExtensions: onlyExts,
                        maxTopEntries: 1
                    )
                    total &+= summary.totalBytes
                    if onlyExts == nil || onlyExts?.isEmpty == true {
                        scannedRoots.append((root: Self.normalizePath(expanded), excludes: excludes))
                    }
                }
            }
            return total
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
