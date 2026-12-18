import AppKit
import CoreKit
import Foundation

public struct InstalledAppScanner: Sendable {
    public let searchDirectories: [String]
    public let excludeAppleApps: Bool

    public init(
        searchDirectories: [String]? = nil,
        excludeAppleApps: Bool = true
    ) {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        self.searchDirectories = searchDirectories ?? [
            "/Applications",
            home + "/Applications",
        ]
        self.excludeAppleApps = excludeAppleApps
    }

    /// Reads Info.plist metadata for any `.app` bundle path (used by both app scanner and Trash watcher).
    public static func readBundleMetadata(at bundlePath: String) -> (name: String, bundleID: String?, version: String?) {
        let infoPlistPath = (bundlePath as NSString).appendingPathComponent("Contents/Info.plist")
        let fallbackName = ((bundlePath as NSString).lastPathComponent as NSString).deletingPathExtension

        guard let data = FileManager.default.contents(atPath: infoPlistPath),
              let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any]
        else {
            return (fallbackName, nil, nil)
        }

        let displayName = (plist["CFBundleDisplayName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let bundleName = (plist["CFBundleName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let name: String
        if let displayName, !displayName.isEmpty {
            name = displayName
        } else if let bundleName, !bundleName.isEmpty {
            name = bundleName
        } else {
            name = fallbackName
        }

        let bundleID = plist["CFBundleIdentifier"] as? String
        let version = (plist["CFBundleShortVersionString"] as? String) ?? (plist["CFBundleVersion"] as? String)
        return (name, bundleID, version)
    }

    public func scanInstalledApps() async -> [InstalledApp] {
        let runningBundleIDs = Set(
            NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier)
        )
        let runningBundlePaths = Set(
            NSWorkspace.shared.runningApplications.compactMap { $0.bundleURL?.standardizedFileURL.path }
        )

        var candidatePaths: [String] = []
        var seenPaths: Set<String> = []
        let fm = FileManager.default

        for dir in searchDirectories {
            guard let children = try? fm.contentsOfDirectory(atPath: dir) else { continue }
            for child in children where child.hasSuffix(".app") {
                let fullPath = (dir as NSString).appendingPathComponent(child)
                let standardized = (fullPath as NSString).standardizingPath
                guard !seenPaths.contains(standardized) else { continue }
                seenPaths.insert(standardized)
                candidatePaths.append(standardized)
            }
        }

        let excludeApple = excludeAppleApps
        return await withTaskGroup(of: InstalledApp?.self, returning: [InstalledApp].self) { group in
            for bundlePath in candidatePaths {
                group.addTask {
                    if Task.isCancelled { return nil }
                    let meta = Self.readBundleMetadata(at: bundlePath)
                    if excludeApple, let bid = meta.bundleID, bid.hasPrefix("com.apple.") {
                        return nil
                    }
                    // Never list ourselves for self-uninstall
                    if meta.bundleID == "com.macbreeze.main" {
                        return nil
                    }
                    let summary = FastDirectoryWalker.scanDirectory(at: bundlePath, maxTopEntries: 1)
                    let attrs = try? FileManager.default.attributesOfItem(atPath: bundlePath)
                    let modDate = attrs?[.modificationDate] as? Date
                    let isRunning = runningBundlePaths.contains(bundlePath)
                        || (meta.bundleID.map { runningBundleIDs.contains($0) } ?? false)

                    return InstalledApp(
                        name: meta.name,
                        bundleIdentifier: meta.bundleID,
                        version: meta.version,
                        bundlePath: bundlePath,
                        bundleSizeBytes: summary.totalBytes,
                        isRunning: isRunning,
                        lastModifiedDate: modDate
                    )
                }
            }

            var apps: [InstalledApp] = []
            for await app in group {
                if let app {
                    apps.append(app)
                }
            }
            return apps.sorted { $0.bundleSizeBytes > $1.bundleSizeBytes }
        }
    }
}
