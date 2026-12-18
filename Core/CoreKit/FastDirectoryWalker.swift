import Darwin
import Foundation

public struct ScannedEntry: Identifiable, Sendable, Equatable {
    public let id: String
    public let path: String
    public let sizeBytes: UInt64
    public let isDirectory: Bool

    public init(path: String, sizeBytes: UInt64, isDirectory: Bool) {
        self.id = path
        self.path = path
        self.sizeBytes = sizeBytes
        self.isDirectory = isDirectory
    }
}

public struct WalkSummary: Sendable {
    public let totalBytes: UInt64
    public let fileCount: Int
    public let topEntries: [ScannedEntry]
}

/// Low-memory, high-speed directory walker built directly on POSIX fts_open().
/// Shared across JunkCleanKit, UninstallerKit, LargeFileKit, and SpaceAnalyzerKit.
public enum FastDirectoryWalker {
    public static func scanDirectory(
        at rootPath: String,
        excludeSubpaths: Set<String> = [],
        onlyExtensions: Set<String>? = nil,
        maxTopEntries: Int = 50,
        onSamplePath: (@Sendable (String) -> Void)? = nil
    ) -> WalkSummary {
        var st = stat()
        guard lstat(rootPath, &st) == 0 else {
            return WalkSummary(totalBytes: 0, fileCount: 0, topEntries: [])
        }

        if (st.st_mode & S_IFMT) == S_IFREG {
            let size = diskSize(from: st)
            return WalkSummary(
                totalBytes: size,
                fileCount: 1,
                topEntries: [ScannedEntry(path: rootPath, sizeBytes: size, isDirectory: false)]
            )
        }

        var childSizes: [String: (size: UInt64, isDir: Bool)] = [:]
        var totalBytes: UInt64 = 0
        var fileCount = 0
        var tick = 0

        let rootNormalized = rootPath.hasSuffix("/") ? String(rootPath.dropLast()) : rootPath
        let rootPrefixLen = rootNormalized.utf8.count

        let cPath = strdup(rootNormalized)
        defer { free(cPath) }
        var paths: [UnsafeMutablePointer<CChar>?] = [cPath, nil]

        guard let fts = fts_open(&paths, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil) else {
            return WalkSummary(totalBytes: 0, fileCount: 0, topEntries: [])
        }
        defer { fts_close(fts) }

        while let entryPtr = fts_read(fts) {
            let entry = entryPtr.pointee
            let info = Int32(entry.fts_info)

            if info == FTS_D {
                if entry.fts_level >= 1, !excludeSubpaths.isEmpty {
                    if entry.fts_level == 1, let namePtr = entry.fts_name_ptr {
                        let name = String(cString: namePtr)
                        if excludeSubpaths.contains(name) {
                            fts_set(fts, entryPtr, FTS_SKIP)
                            continue
                        }
                    }
                    if let pathPtr = entry.fts_path {
                        let fullPath = String(cString: pathPtr)
                        if fullPath.utf8.count > rootPrefixLen + 1 {
                            let relStart = fullPath.utf8.index(fullPath.utf8.startIndex, offsetBy: rootPrefixLen + 1)
                            let relPath = String(fullPath[relStart...])
                            if excludeSubpaths.contains(relPath) {
                                fts_set(fts, entryPtr, FTS_SKIP)
                                continue
                            }
                        }
                    }
                }
                continue
            }

            guard info == FTS_F || info == FTS_SL || info == FTS_SLNONE else {
                continue
            }

            guard let pathPtr = entry.fts_path, let statPtr = entry.fts_statp else {
                continue
            }

            let fullPath = String(cString: pathPtr)

            if let onlyExts = onlyExtensions, !onlyExts.isEmpty {
                let ext = (fullPath as NSString).pathExtension.lowercased()
                if !onlyExts.contains(ext) {
                    continue
                }
            }

            let size = diskSize(from: statPtr.pointee)
            totalBytes &+= size
            fileCount += 1

            if fullPath.utf8.count > rootPrefixLen + 1 {
                let relStart = fullPath.utf8.index(fullPath.utf8.startIndex, offsetBy: rootPrefixLen + 1)
                let relSlice = fullPath[relStart...]
                let topName: Substring
                let isDir: Bool
                if let slashIdx = relSlice.firstIndex(of: "/") {
                    topName = relSlice[..<slashIdx]
                    isDir = true
                } else {
                    topName = relSlice
                    isDir = false
                }
                let childPath = rootNormalized + "/" + topName
                if var existing = childSizes[childPath] {
                    existing.size &+= size
                    childSizes[childPath] = existing
                } else {
                    childSizes[childPath] = (size, isDir)
                }
            }

            tick += 1
            if tick % 128 == 0 {
                onSamplePath?(fullPath)
            }
        }

        let topEntries = childSizes
            .map { path, meta in
                ScannedEntry(path: path, sizeBytes: meta.size, isDirectory: meta.isDir)
            }
            .sorted { $0.sizeBytes > $1.sizeBytes }
            .prefix(maxTopEntries)
            .map { $0 }

        return WalkSummary(totalBytes: totalBytes, fileCount: fileCount, topEntries: topEntries)
    }

    /// Returns the minimal set of paths whose removal deletes exactly the files `scanDirectory`
    /// counts for the same arguments, and nothing else.
    ///
    /// - With `onlyExtensions`, every matching file is returned individually, so a folder that merely
    ///   contains a matching file is never removed as a whole.
    /// - With `excludeSubpaths`, a directory that is an ancestor of an excluded subpath is descended into
    ///   instead of being returned, so nested exclusions (e.g. `Google/Chrome`) survive.
    /// - Symlinks inside the root are returned as themselves and never followed.
    public static func deletionTargets(
        at rootPath: String,
        excludeSubpaths: Set<String> = [],
        onlyExtensions: Set<String>? = nil
    ) -> [ScannedEntry] {
        let root = rootPath.count > 1 && rootPath.hasSuffix("/") ? String(rootPath.dropLast()) : rootPath
        var st = stat()
        guard lstat(root, &st) == 0 else { return [] }

        let extFilter = onlyExtensions.flatMap { $0.isEmpty ? nil : $0 }
        let rootType = st.st_mode & S_IFMT

        if rootType != S_IFDIR {
            // A rule root that is itself a symlink is left alone, as before.
            guard rootType == S_IFREG else { return [] }
            if let extFilter, !extFilter.contains((root as NSString).pathExtension.lowercased()) {
                return []
            }
            return [ScannedEntry(path: root, sizeBytes: diskSize(from: st), isDirectory: false)]
        }

        if let extFilter {
            return matchingFiles(under: root, excludeSubpaths: excludeSubpaths, onlyExtensions: extFilter)
        }

        var targets: [ScannedEntry] = []
        collectWholeTargets(in: root, relativePrefix: "", excludeSubpaths: excludeSubpaths, into: &targets)
        return targets
    }

    /// Walks `directory` and returns each child as a whole-removal target, descending only into
    /// children that contain an excluded subpath.
    private static func collectWholeTargets(
        in directory: String,
        relativePrefix: String,
        excludeSubpaths: Set<String>,
        into targets: inout [ScannedEntry]
    ) {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory) else { return }

        for name in names.sorted() {
            let rel = relativePrefix.isEmpty ? name : relativePrefix + "/" + name
            if excludeSubpaths.contains(rel) { continue }

            let childPath = directory + "/" + name
            var st = stat()
            guard lstat(childPath, &st) == 0 else { continue }
            let isRealDirectory = (st.st_mode & S_IFMT) == S_IFDIR

            if isRealDirectory, excludeSubpaths.contains(where: { $0.hasPrefix(rel + "/") }) {
                collectWholeTargets(in: childPath, relativePrefix: rel, excludeSubpaths: excludeSubpaths, into: &targets)
                continue
            }

            let walk = scanDirectory(at: childPath, maxTopEntries: 0)
            guard walk.fileCount > 0 else { continue }
            targets.append(ScannedEntry(path: childPath, sizeBytes: walk.totalBytes, isDirectory: isRealDirectory))
        }
    }

    /// Returns every file or symlink under `root` whose extension is in `onlyExtensions`,
    /// honoring the same directory exclusions as `scanDirectory`.
    private static func matchingFiles(
        under root: String,
        excludeSubpaths: Set<String>,
        onlyExtensions: Set<String>
    ) -> [ScannedEntry] {
        let rootPrefixLen = root.utf8.count
        let cPath = strdup(root)
        defer { free(cPath) }
        var paths: [UnsafeMutablePointer<CChar>?] = [cPath, nil]

        guard let fts = fts_open(&paths, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil) else { return [] }
        defer { fts_close(fts) }

        var targets: [ScannedEntry] = []
        while let entryPtr = fts_read(fts) {
            let entry = entryPtr.pointee
            let info = Int32(entry.fts_info)
            guard let pathPtr = entry.fts_path else { continue }
            let fullPath = String(cString: pathPtr)

            if info == FTS_D {
                if entry.fts_level >= 1, !excludeSubpaths.isEmpty, fullPath.utf8.count > rootPrefixLen + 1 {
                    let relStart = fullPath.utf8.index(fullPath.utf8.startIndex, offsetBy: rootPrefixLen + 1)
                    if excludeSubpaths.contains(String(fullPath[relStart...])) {
                        fts_set(fts, entryPtr, FTS_SKIP)
                    }
                }
                continue
            }

            guard info == FTS_F || info == FTS_SL || info == FTS_SLNONE,
                  let statPtr = entry.fts_statp,
                  onlyExtensions.contains((fullPath as NSString).pathExtension.lowercased()) else {
                continue
            }
            targets.append(ScannedEntry(path: fullPath, sizeBytes: diskSize(from: statPtr.pointee), isDirectory: false))
        }
        return targets
    }

    @inline(__always)
    private static func diskSize(from st: stat) -> UInt64 {
        let allocated = UInt64(max(0, st.st_blocks)) * 512
        let logical = UInt64(max(0, st.st_size))
        return allocated > 0 ? min(allocated, logical) : logical
    }
}

private extension FTSENT {
    var fts_name_ptr: UnsafePointer<CChar>? {
        withUnsafePointer(to: self.fts_name) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: 1) { $0 }
        }
    }
}
