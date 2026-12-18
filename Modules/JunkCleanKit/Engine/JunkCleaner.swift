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

        var privilegedPaths: [String] = []

        for result in results where result.isSelected && result.totalBytes > 0 {
            if result.rule.requiresRoot {
                privilegedPaths.append(contentsOf: result.topEntries.map(\.path))
                continue
            }

            for entry in result.topEntries {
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
                    }
                }
            }
        }

        return CleanSummary(
            freedBytes: freedBytes,
            removedCount: removedCount,
            skippedCount: skippedCount,
            errors: errors,
            isDryRun: dryRun
        )
    }

    public static func isSafeToDelete(path: String) -> Bool {
        PathSafetyGuard.isSafeUserPath(path)
    }

    public static func isSafePrivilegedPath(_ path: String) -> Bool {
        PathSafetyGuard.isSafePrivilegedPath(path)
    }
}
