import AppKit
import CoreKit
import CoreServices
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

    /// When the app was last opened and when it was installed, from the Spotlight metadata
    /// macOS keeps for every app (LaunchServices updates the last-used date on each launch).
    public static func readUsageDates(at bundlePath: String) -> (lastUsed: Date?, dateAdded: Date?) {
        guard let item = MDItemCreate(kCFAllocatorDefault, bundlePath as CFString) else {
            return (nil, nil)
        }
        let lastUsed = MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date
        let dateAdded = MDItemCopyAttribute(item, kMDItemDateAdded) as? Date
        return (lastUsed, dateAdded)
    }

    /// Every installed app with its metadata but without its size (`bundleSizeBytes` is 0),
    /// sorted by name. Fast enough to show the list at once; sizes come from `bundleSize(at:)`.
    public func listInstalledApps() async -> [InstalledApp] {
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
        var apps: [InstalledApp] = []
        for bundlePath in candidatePaths {
            if Task.isCancelled { break }
            let meta = Self.readBundleMetadata(at: bundlePath)
            if excludeApple, let bid = meta.bundleID, bid.hasPrefix("com.apple.") {
                continue
            }
            // Never list ourselves for self-uninstall
            if meta.bundleID == "com.macbreeze.main" {
                continue
            }
            let attrs = try? fm.attributesOfItem(atPath: bundlePath)
            let modDate = attrs?[.modificationDate] as? Date
            let isRunning = runningBundlePaths.contains(bundlePath)
                || (meta.bundleID.map { runningBundleIDs.contains($0) } ?? false)
            let usage = Self.readUsageDates(at: bundlePath)

            apps.append(InstalledApp(
                name: meta.name,
                bundleIdentifier: meta.bundleID,
                version: meta.version,
                bundlePath: bundlePath,
                bundleSizeBytes: 0,
                isRunning: isRunning,
                lastModifiedDate: modDate,
                lastUsedDate: usage.lastUsed,
                dateAdded: usage.dateAdded
            ))
        }
        return apps.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Total size of an app bundle on disk. Slow for large apps; call it off the main thread.
    public static func bundleSize(at bundlePath: String) -> UInt64 {
        FastDirectoryWalker.scanDirectory(at: bundlePath, maxTopEntries: 1).totalBytes
    }

    /// Every installed app with its size, largest first.
    public func scanInstalledApps() async -> [InstalledApp] {
        let listed = await listInstalledApps()
        return await withTaskGroup(of: InstalledApp.self, returning: [InstalledApp].self) { group in
            for app in listed {
                group.addTask {
                    app.withBundleSize(Self.bundleSize(at: app.bundlePath))
                }
            }
            var apps: [InstalledApp] = []
            for await app in group {
                apps.append(app)
            }
            return apps.sorted { $0.bundleSizeBytes > $1.bundleSizeBytes }
        }
    }
}
