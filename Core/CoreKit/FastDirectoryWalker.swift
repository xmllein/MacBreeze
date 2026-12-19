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
///
/// The hot loop does no per-file string work: a file's path is only turned into a `String`
/// when it is sampled for progress, its top-level child is tracked from `fts_level` instead of
/// being cut out of its path, and its name is read in place from the fts path buffer.
public enum FastDirectoryWalker {
    /// - Parameters:
    ///   - maxTopEntries: How many of the root's largest children to return. 0 skips the
    ///     per-child bookkeeping entirely when only the total is needed.
    ///   - cancellable: Stop early, with a partial result, once the current task is cancelled.
    ///     Leave it off where a partial result would be acted on.
    public static func scanDirectory(
        at rootPath: String,
        excludeSubpaths: Set<String> = [],
        onlyExtensions: Set<String>? = nil,
        maxTopEntries: Int = 50,
        cancellable: Bool = false,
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

        let rootNormalized = rootPath.hasSuffix("/") ? String(rootPath.dropLast()) : rootPath
        let rootPrefixLen = rootNormalized.utf8.count
        let extFilter = onlyExtensions.flatMap { $0.isEmpty ? nil : $0 }
        let trackTop = maxTopEntries > 0
        // The deepest level an exclusion can match; directories below it are never looked up.
        let excludeDepth = excludeSubpaths.reduce(0) { max($0, $1.split(separator: "/").count) }

        var tops: [TopChild] = []
        var currentTopDirectory = -1
        var totalBytes: UInt64 = 0
        var fileCount = 0
        var tick = 0

        let cPath = strdup(rootNormalized)
        defer { free(cPath) }
        var paths: [UnsafeMutablePointer<CChar>?] = [cPath, nil]

        guard let fts = fts_open(&paths, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil) else {
            return WalkSummary(totalBytes: 0, fileCount: 0, topEntries: [])
        }
        defer { fts_close(fts) }

        while let entryPtr = fts_read(fts) {
            let info = Int32(entryPtr.pointee.fts_info)
            let level = Int(entryPtr.pointee.fts_level)

            if info == FTS_D {
                guard level >= 1 else { continue }
                if level <= excludeDepth,
                   isExcluded(entryPtr, level: level, rootPrefixLen: rootPrefixLen, excludeSubpaths: excludeSubpaths) {
                    fts_set(fts, entryPtr, FTS_SKIP)
                    if level == 1 { currentTopDirectory = -1 }
                    continue
                }
                if level == 1, trackTop {
                    tops.append(TopChild(name: entryName(entryPtr), isDirectory: true))
                    currentTopDirectory = tops.count - 1
                }
                continue
            }

            guard info == FTS_F || info == FTS_SL || info == FTS_SLNONE,
                  let statPtr = entryPtr.pointee.fts_statp else {
                continue
            }

            if let extFilter, !extFilter.contains(lowercasedExtension(entryPtr)) {
                continue
            }

            let size = diskSize(from: statPtr.pointee)
            totalBytes &+= size
            fileCount += 1

            if trackTop {
                if level == 1 {
                    tops.append(TopChild(name: entryName(entryPtr), isDirectory: false, size: size, files: 1))
                } else if currentTopDirectory >= 0 {
                    tops[currentTopDirectory].size &+= size
                    tops[currentTopDirectory].files += 1
                }
            }

            tick &+= 1
            if tick & 0xFF == 0 {
                if let onSamplePath, let pathPtr = entryPtr.pointee.fts_path {
                    onSamplePath(String(cString: pathPtr))
                }
                if cancellable, Task.isCancelled { break }
            }
        }

        guard trackTop else {
            return WalkSummary(totalBytes: totalBytes, fileCount: fileCount, topEntries: [])
        }

        // Folders without a counted file never show, as before.
        let topEntries = tops
            .filter { $0.files > 0 }
            .sorted { $0.size > $1.size }
            .prefix(maxTopEntries)
            .map { ScannedEntry(path: rootNormalized + "/" + $0.name, sizeBytes: $0.size, isDirectory: $0.isDirectory) }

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

        let excludeDepth = excludeSubpaths.reduce(0) { max($0, $1.split(separator: "/").count) }
        var targets: [ScannedEntry] = []
        while let entryPtr = fts_read(fts) {
            let info = Int32(entryPtr.pointee.fts_info)
            let level = Int(entryPtr.pointee.fts_level)

            if info == FTS_D {
                if level >= 1, level <= excludeDepth,
                   isExcluded(entryPtr, level: level, rootPrefixLen: rootPrefixLen, excludeSubpaths: excludeSubpaths) {
                    fts_set(fts, entryPtr, FTS_SKIP)
                }
                continue
            }

            guard info == FTS_F || info == FTS_SL || info == FTS_SLNONE,
                  let statPtr = entryPtr.pointee.fts_statp,
                  let pathPtr = entryPtr.pointee.fts_path,
                  onlyExtensions.contains(lowercasedExtension(entryPtr)) else {
                continue
            }
            targets.append(ScannedEntry(
                path: String(cString: pathPtr),
                sizeBytes: diskSize(from: statPtr.pointee),
                isDirectory: false
            ))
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

extension FastDirectoryWalker {
    /// The name of the entry fts just returned, read from the end of its path. fts keeps the
    /// whole path of the current entry in its buffer, so this needs no extra allocation beyond
    /// the `String` itself. (`fts_name` cannot be used from Swift: copying `FTSENT` keeps only
    /// the first byte of that flexible array.)
    public static func entryName(_ entry: UnsafeMutablePointer<FTSENT>) -> String {
        guard let pathPtr = entry.pointee.fts_path else { return "" }
        let offset = Int(entry.pointee.fts_pathlen) - Int(entry.pointee.fts_namelen)
        guard offset >= 0 else { return String(cString: pathPtr) }
        return String(cString: pathPtr + offset)
    }

    /// The entry's file extension, lowercased, with the same rules as `NSString.pathExtension`.
    static func lowercasedExtension(_ entry: UnsafeMutablePointer<FTSENT>) -> String {
        (entryName(entry) as NSString).pathExtension.lowercased()
    }

    /// Whether the directory `entry` is one of `excludeSubpaths`, which are relative to the root.
    static func isExcluded(
        _ entry: UnsafeMutablePointer<FTSENT>,
        level: Int,
        rootPrefixLen: Int,
        excludeSubpaths: Set<String>
    ) -> Bool {
        if level == 1 {
            return excludeSubpaths.contains(entryName(entry))
        }
        guard let pathPtr = entry.pointee.fts_path else { return false }
        let fullPath = String(cString: pathPtr)
        guard fullPath.utf8.count > rootPrefixLen + 1 else { return false }
        let relStart = fullPath.utf8.index(fullPath.utf8.startIndex, offsetBy: rootPrefixLen + 1)
        return excludeSubpaths.contains(String(fullPath[relStart...]))
    }

    /// One direct child of the scanned root and what was counted inside it.
    struct TopChild {
        let name: String
        let isDirectory: Bool
        var size: UInt64 = 0
        var files: Int = 0
    }
}
