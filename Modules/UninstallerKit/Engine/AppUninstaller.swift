import AppKit
import CoreKit
import Foundation
import XPCKit

public struct AppUninstaller: Sendable {
    private let helperClient: PrivilegedHelperClient

    public init(helperClient: PrivilegedHelperClient = PrivilegedHelperClient()) {
        self.helperClient = helperClient
    }

    /// Safely uninstalls an app (optional) and its selected leftovers.
    /// Defaults to moving items to Trash so the user can always recover if needed.
    public func uninstall(
        appName: String,
        bundlePath: String?,
        bundleIdentifier: String?,
        leftovers: [AppLeftoverItem],
        moveToTrash: Bool = true,
        dryRun: Bool = false
    ) async -> UninstallSummary {
        // 1. Gracefully terminate running app before moving bundle
        if !dryRun, let bundleID = bundleIdentifier {
            await terminateRunningApp(bundleIdentifier: bundleID)
        }

        let fm = FileManager.default
        var removedCount = 0
        var freedBytes: UInt64 = 0
        var failedPaths: [String] = []
        var privilegedPaths: [String] = []
        var trashedItems: [TrashedItem] = []

        // 2. Remove or trash app bundle if requested
        if let bundlePath {
            if PathSafetyGuard.isSafeUninstallAppPath(bundlePath) {
                let size = FastDirectoryWalker.scanDirectory(at: bundlePath, maxTopEntries: 1).totalBytes
                if dryRun {
                    removedCount += 1
                    freedBytes &+= size
                } else {
                    do {
                        if let trashed = try removeOrTrash(path: bundlePath, moveToTrash: moveToTrash, fileManager: fm) {
                            trashedItems.append(trashed)
                        }
                        removedCount += 1
                        freedBytes &+= size
                    } catch {
                        failedPaths.append(bundlePath)
                    }
                }
            } else {
                failedPaths.append(bundlePath)
            }
        }

        // 3. Remove or trash selected leftovers
        for item in leftovers where item.isSelected {
            if item.requiresPrivileged {
                if PathSafetyGuard.isSafePrivilegedPath(item.path) {
                    privilegedPaths.append(item.path)
                } else {
                    failedPaths.append(item.path)
                }
                continue
            }

            guard PathSafetyGuard.isSafeUserPath(item.path) else {
                failedPaths.append(item.path)
                continue
            }

            if dryRun {
                removedCount += 1
                freedBytes &+= item.sizeBytes
                continue
            }

            do {
                if let trashed = try removeOrTrash(path: item.path, moveToTrash: moveToTrash, fileManager: fm) {
                    trashedItems.append(trashed)
                }
                removedCount += 1
                freedBytes &+= item.sizeBytes
            } catch {
                failedPaths.append(item.path)
            }
        }

        // 4. Delegate privileged leftovers to XPC helper if installed
        if !privilegedPaths.isEmpty && !dryRun {
            if let freed = try? await helperClient.removePrivilegedPaths(privilegedPaths) {
                freedBytes &+= UInt64(max(0, freed))
                removedCount += privilegedPaths.count
            } else {
                failedPaths.append(contentsOf: privilegedPaths)
            }
        } else if !privilegedPaths.isEmpty && dryRun {
            removedCount += privilegedPaths.count
        }

        return UninstallSummary(
            appName: appName,
            removedCount: removedCount,
            freedBytes: freedBytes,
            failedPaths: failedPaths,
            movedToTrash: moveToTrash,
            trashedItems: trashedItems
        )
    }

    /// Returns where the item went in the Trash; nil when it was deleted outright or macOS did
    /// not say.
    private func removeOrTrash(path: String, moveToTrash: Bool, fileManager: FileManager) throws -> TrashedItem? {
        let url = URL(fileURLWithPath: path)
        if moveToTrash {
            var resultingURL: NSURL?
            try fileManager.trashItem(at: url, resultingItemURL: &resultingURL)
            return resultingURL?.path.map { TrashedItem(originalPath: path, trashedPath: $0) }
        } else {
            try fileManager.removeItem(at: url)
            return nil
        }
    }

    @MainActor
    private func terminateRunningApp(bundleIdentifier: String) {
        let running = NSWorkspace.shared.runningApplications.filter {
            $0.bundleIdentifier == bundleIdentifier && !$0.isTerminated
        }
        for app in running {
            app.terminate()
        }
    }
}
