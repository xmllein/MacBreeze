import Foundation

/// Centralized path normalization and deletion safety guard shared across all cleaner modules.
public enum PathSafetyGuard {
    public static let privilegedAllowedPrefixes: [String] = [
        "/Library/Logs/DiagnosticReports/",
        "/Library/Caches/",
        "/var/db/diagnostics/"
    ]

    public static func expandPath(_ rawPath: String) -> String {
        if rawPath.hasPrefix("~/") {
            let home = FileManager.default.homeDirectoryForCurrentUser.path
            return home + "/" + rawPath.dropFirst(2)
        }
        return (rawPath as NSString).expandingTildeInPath
    }

    /// Hard guard against accidentally deleting critical OS or user root directories.
    public static func isSafeUserPath(_ path: String) -> Bool {
        let normalized = (path as NSString).standardizingPath
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let forbidden: Set<String> = [
            "/", "/System", "/Applications", "/Users", "/Library", "/bin", "/sbin", "/usr", "/var",
            home,
            home + "/Library",
            home + "/Desktop",
            home + "/Documents",
            home + "/Downloads",
            home + "/.Trash",
            home + "/Library/Caches",
            home + "/Library/Logs",
        ]
        if forbidden.contains(normalized) { return false }
        if normalized.hasPrefix("/System/") { return false }
        let userTmp = (NSTemporaryDirectory() as NSString).standardizingPath
        return normalized.hasPrefix(home + "/")
            || normalized.hasPrefix("/tmp/")
            || normalized.hasPrefix("/private/tmp/")
            || (!userTmp.isEmpty && normalized.hasPrefix(userTmp + "/"))
    }

    /// Lexical check for root-level deletion: `path` must be absolute, contain no `.` or `..`
    /// components, and lie strictly below one of `allowedPrefixes` (or below that prefix's
    /// canonical form, e.g. `/private/var/...` for `/var/...`).
    ///
    /// This does not look at the file system. The privileged helper also calls
    /// `PrivilegedPathValidator.resolve`, which refuses symlinked components.
    public static func isSafePrivilegedPath(_ path: String, allowedPrefixes: [String] = privilegedAllowedPrefixes) -> Bool {
        guard let components = PrivilegedPathValidator.lexicalComponents(of: path) else { return false }
        return PrivilegedPathValidator.matchAllowedRoot(components, allowedPrefixes: allowedPrefixes) != nil
    }

    /// Guard for uninstalling third-party `.app` bundles from `/Applications` or `~/Applications`.
    public static func isSafeUninstallAppPath(_ path: String) -> Bool {
        let normalized = (path as NSString).standardizingPath
        guard normalized.hasSuffix(".app") else { return false }
        if normalized.hasPrefix("/System/") { return false }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let allowedRoots = ["/Applications/", home + "/Applications/"]
        return allowedRoots.contains { root in
            normalized.hasPrefix(root) && normalized.count > root.count + 4
        }
    }

    /// Guard for moving user files, leftovers, or third-party app bundles to Trash.
    public static func isSafeTrashTarget(_ path: String) -> Bool {
        isSafeUserPath(path) || isSafeUninstallAppPath(path)
    }
}
