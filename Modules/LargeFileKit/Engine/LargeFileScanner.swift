import CoreKit
import Darwin
import Foundation

/// High-speed POSIX fts_open() scanner for finding large idle files without descending into app bundles or system libraries.
public struct LargeFileScanner: Sendable {
    public let minSizeBytes: UInt64
    public let maxResults: Int
    public let excludeDirectoryNames: Set<String>
    public let skipPackageExtensions: Set<String>

    public init(
        minSizeBytes: UInt64 = 50 * 1_000_000,
        maxResults: Int = 300,
        excludeDirectoryNames: Set<String> = [
            "Library", ".Trash", ".git", "node_modules", ".venv", "venv",
            "DerivedData", "CloudStorage", "Mobile Documents"
        ],
        skipPackageExtensions: Set<String> = [
            "app", "photoslibrary", "framework", "xcodeproj", "xcworkspace", "bundle", "kext", "plugin"
        ]
    ) {
        self.minSizeBytes = minSizeBytes
        self.maxResults = maxResults
        self.excludeDirectoryNames = excludeDirectoryNames
        self.skipPackageExtensions = skipPackageExtensions
    }

    public static func defaultSearchDirectories() -> [String] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return [
            home + "/Downloads",
            home + "/Desktop",
            home + "/Documents",
            home + "/Movies",
            home + "/Music",
            home + "/Pictures",
        ]
    }

    public func scan(directories: [String]? = nil) -> AsyncStream<LargeFileScanProgress> {
        let targets = directories ?? Self.defaultSearchDirectories()
        let minSize = self.minSizeBytes
        let maxResults = self.maxResults
        let excludeNames = self.excludeDirectoryNames
        let skipPkgExts = self.skipPackageExtensions

        return AsyncStream { continuation in
            let task = Task.detached(priority: .userInitiated) {
                var matched: [LargeFileItem] = []
                var scannedFiles = 0
                var tick = 0

                for dir in targets {
                    if Task.isCancelled { break }
                    let normalized = (dir as NSString).standardizingPath
                    guard FileManager.default.fileExists(atPath: normalized) else { continue }

                    let cPath = strdup(normalized)
                    defer { free(cPath) }
                    var paths: [UnsafeMutablePointer<CChar>?] = [cPath, nil]
                    guard let fts = fts_open(&paths, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil) else {
                        continue
                    }
                    defer { fts_close(fts) }

                    while let entryPtr = fts_read(fts) {
                        if Task.isCancelled { break }
                        let entry = entryPtr.pointee
                        let info = Int32(entry.fts_info)

                        if info == FTS_D {
                            if entry.fts_level >= 1, let pathPtr = entry.fts_path {
                                let fullPath = String(cString: pathPtr)
                                let name = (fullPath as NSString).lastPathComponent
                                let ext = (name as NSString).pathExtension.lowercased()
                                if excludeNames.contains(name) || (!ext.isEmpty && skipPkgExts.contains(ext)) {
                                    fts_set(fts, entryPtr, FTS_SKIP)
                                    continue
                                }
                            }
                            continue
                        }

                        guard info == FTS_F else { continue }
                        guard let pathPtr = entry.fts_path, let statPtr = entry.fts_statp else { continue }

                        scannedFiles += 1
                        let st = statPtr.pointee
                        let size = Self.diskSize(from: st)
                        let fullPath = String(cString: pathPtr)

                        if size >= minSize {
                            let modDate = Date(timeIntervalSince1970: TimeInterval(st.st_mtimespec.tv_sec))
                            matched.append(
                                LargeFileItem(
                                    path: fullPath,
                                    sizeBytes: size,
                                    modifiedDate: modDate
                                )
                            )
                        }

                        tick += 1
                        if tick % 256 == 0 {
                            continuation.yield(
                                LargeFileScanProgress(
                                    currentPath: fullPath,
                                    scannedFiles: scannedFiles,
                                    items: [],
                                    isFinished: false,
                                    matchedCount: matched.count
                                )
                            )
                        }
                    }
                }

                if !Task.isCancelled {
                    matched.sort { $0.sizeBytes > $1.sizeBytes }
                    if matched.count > maxResults {
                        matched = Array(matched.prefix(maxResults))
                    }
                    continuation.yield(
                        LargeFileScanProgress(
                            currentPath: "",
                            scannedFiles: scannedFiles,
                            items: matched,
                            isFinished: true,
                            matchedCount: matched.count
                        )
                    )
                }
                continuation.finish()
            }

            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    public static func trashFiles(_ items: [LargeFileItem], dryRun: Bool = false) -> LargeFileCleanSummary {
        let fm = FileManager.default
        var removedCount = 0
        var freedBytes: UInt64 = 0
        var failedPaths: [String] = []
        var trashedItems: [TrashedItem] = []

        for item in items where item.isSelected {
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
                var resultingURL: NSURL?
                try fm.trashItem(at: URL(fileURLWithPath: item.path), resultingItemURL: &resultingURL)
                if let trashedPath = resultingURL?.path {
                    trashedItems.append(TrashedItem(originalPath: item.path, trashedPath: trashedPath))
                }
                removedCount += 1
                freedBytes &+= item.sizeBytes
            } catch {
                failedPaths.append(item.path)
            }
        }

        return LargeFileCleanSummary(
            removedCount: removedCount,
            freedBytes: freedBytes,
            failedPaths: failedPaths,
            trashedItems: trashedItems
        )
    }

    @inline(__always)
    private static func diskSize(from st: stat) -> UInt64 {
        let allocated = UInt64(max(0, st.st_blocks)) * 512
        let logical = UInt64(max(0, st.st_size))
        return allocated > 0 ? min(allocated, logical) : logical
    }
}
