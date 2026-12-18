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
