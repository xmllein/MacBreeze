import CoreKit
import Foundation

/// Scans macOS Library directories for application residual files (caches, preferences, containers, launch agents, etc.).
public struct AppLeftoverScanner: Sendable {
    public let homeDirectory: String
    public let includeSystemLibrary: Bool

    private static let genericStopWords: Set<String> = [
        "app", "apps", "mac", "macos", "apple", "pro", "lite", "free", "plus", "mini",
        "tool", "tools", "helper", "agent", "daemon", "client", "desktop", "studio",
        "viewer", "player", "editor", "reader", "manager", "cleaner", "installer",
        "updater", "service", "system", "com", "org", "net", "io", "dev", "co",
    ]

    public init(
        homeDirectory: String = FileManager.default.homeDirectoryForCurrentUser.path,
        includeSystemLibrary: Bool = true
    ) {
        self.homeDirectory = homeDirectory
        self.includeSystemLibrary = includeSystemLibrary
    }

    public func scanLeftovers(appName: String, bundleIdentifier: String?) -> [AppLeftoverItem] {
        let tokens = buildMatchTokens(appName: appName, bundleIdentifier: bundleIdentifier)
        guard !tokens.exactIDs.isEmpty || !tokens.nameKeys.isEmpty else {
            return []
        }

        let userLocations: [(subpath: String, kind: LeftoverKind)] = [
            ("Library/Application Support", .applicationSupport),
            ("Library/Caches", .caches),
            ("Library/Preferences", .preferences),
            ("Library/Saved Application State", .savedState),
            ("Library/Containers", .containers),
            ("Library/Group Containers", .groupContainers),
            ("Library/HTTPStorages", .httpStorages),
            ("Library/WebKit", .webKit),
            ("Library/Logs", .logs),
            ("Library/LaunchAgents", .launchAgents),
            ("Library/Application Scripts", .applicationScripts),
            ("Library/Cookies", .cookies),
        ]

        var found: [AppLeftoverItem] = []
        var seenPaths: Set<String> = []

        for loc in userLocations {
            let dirPath = (homeDirectory as NSString).appendingPathComponent(loc.subpath)
            scanDirectory(
                dirPath,
                kind: loc.kind,
                tokens: tokens,
                requiresPrivileged: false,
                seenPaths: &seenPaths,
                into: &found
            )
        }

        if includeSystemLibrary {
            let systemLocations: [(path: String, kind: LeftoverKind)] = [
                ("/Library/Application Support", .applicationSupport),
                ("/Library/Caches", .caches),
                ("/Library/Preferences", .preferences),
                ("/Library/LaunchAgents", .launchAgents),
                ("/Library/LaunchDaemons", .launchAgents),
            ]
            for loc in systemLocations {
                scanDirectory(
                    loc.path,
                    kind: loc.kind,
                    tokens: tokens,
                    requiresPrivileged: true,
                    seenPaths: &seenPaths,
                    into: &found
                )
            }
        }

        return found.sorted { $0.sizeBytes > $1.sizeBytes }
    }

    private struct MatchTokens {
        let exactIDs: [String]
        let nameKeys: [String]
    }

    private func buildMatchTokens(appName: String, bundleIdentifier: String?) -> MatchTokens {
        var exactIDs: [String] = []
        var nameKeys: [String] = []

        if let rawID = bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines), !rawID.isEmpty {
            let lowered = rawID.lowercased()
            exactIDs.append(lowered)

            // Also capture the last segment if distinctive (e.g. com.spotify.client -> spotify from middle/last)
            let parts = lowered.split(separator: ".").map(String.init)
            if parts.count >= 2 {
                for segment in parts.dropFirst() {
                    if segment.count >= 5, !Self.genericStopWords.contains(segment) {
                        if !nameKeys.contains(segment) {
                            nameKeys.append(segment)
                        }
                    }
                }
            }
        }

        let trimmedName = appName.trimmingCharacters(in: .whitespacesAndNewlines)
        let loweredName = trimmedName.lowercased()
        if loweredName.count >= 4, !Self.genericStopWords.contains(loweredName) {
            if !nameKeys.contains(loweredName) {
                nameKeys.append(loweredName)
            }
        }

        let compactName = loweredName.replacingOccurrences(of: " ", with: "")
        if compactName.count >= 4, compactName != loweredName, !Self.genericStopWords.contains(compactName) {
            if !nameKeys.contains(compactName) {
                nameKeys.append(compactName)
            }
        }

        return MatchTokens(exactIDs: exactIDs, nameKeys: nameKeys)
    }

    private func scanDirectory(
        _ directoryPath: String,
        kind: LeftoverKind,
        tokens: MatchTokens,
        requiresPrivileged: Bool,
        seenPaths: inout Set<String>,
        into output: inout [AppLeftoverItem]
    ) {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(atPath: directoryPath) else {
            return
        }

        for entry in entries {
            if entry.hasPrefix(".") { continue }
            guard matchesEntry(entry, kind: kind, tokens: tokens) else { continue }

            let fullPath = (directoryPath as NSString).appendingPathComponent(entry)
            let standardized = (fullPath as NSString).standardizingPath
            guard !seenPaths.contains(standardized) else { continue }

            // Safety: never touch Apple system items
            let lowerEntry = entry.lowercased()
            if lowerEntry.hasPrefix("com.apple.") || lowerEntry == "apple" {
                continue
            }

            seenPaths.insert(standardized)
            let walk = FastDirectoryWalker.scanDirectory(at: standardized, maxTopEntries: 1)
            output.append(
                AppLeftoverItem(
                    path: standardized,
                    name: entry,
                    kind: kind,
                    sizeBytes: walk.totalBytes,
                    requiresPrivileged: requiresPrivileged
                )
            )
        }
    }

    private func matchesEntry(_ entryName: String, kind: LeftoverKind, tokens: MatchTokens) -> Bool {
        let lower = entryName.lowercased()
        let stem = (lower as NSString).deletingPathExtension

        for bid in tokens.exactIDs {
            if lower == bid || stem == bid {
                return true
            }
            if lower.hasPrefix(bid + ".") || lower.hasPrefix(bid + "-") || lower.hasPrefix(bid + "_") {
                return true
            }
            // Group Containers are often formatted as "<TeamID>.<bundleID>" or "<TeamID>.group.<bundleID>"
            if kind == .groupContainers && lower.contains(bid) {
                return true
            }
        }

        // For preferences/containers/launchAgents, avoid loose substring matches to prevent false positives
        if kind == .preferences || kind == .containers || kind == .savedState || kind == .launchAgents {
            for key in tokens.nameKeys {
                if stem == key || lower.hasPrefix(key + ".") || lower.contains("." + key + ".") || stem.hasSuffix("." + key) {
                    return true
                }
            }
            return false
        }

        for key in tokens.nameKeys {
            if lower == key || stem == key {
                return true
            }
            if lower.hasPrefix(key + " ") || lower.hasPrefix(key + "-") || lower.hasPrefix(key + ".") || lower.hasPrefix(key + "_") {
                return true
            }
        }

        return false
    }
}
