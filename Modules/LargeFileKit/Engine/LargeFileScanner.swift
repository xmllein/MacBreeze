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
                let roots = targets
                    .map { ($0 as NSString).standardizingPath }
                    .filter { FileManager.default.fileExists(atPath: $0) }
                let counters = LockedValue((scanned: 0, matched: 0))
                let throttle = ProgressThrottle(interval: 0.05)

                // The search folders are independent, so they are walked at the same time.
                let perRoot = await ScanConcurrency.orderedMap(roots) { root in
                    Self.walk(
                        root: root,
                        minSize: minSize,
                        excludeNames: excludeNames,
                        skipPackageExtensions: skipPkgExts,
                        counters: counters,
                        onSample: { path in
                            guard throttle.shouldEmit() else { return }
                            let snapshot = counters.withLock { $0 }
                            continuation.yield(
                                LargeFileScanProgress(
                                    currentPath: path,
                                    scannedFiles: snapshot.scanned,
                                    items: [],
                                    isFinished: false,
                                    matchedCount: snapshot.matched
                                )
                            )
                        }
                    )
                }

                if !Task.isCancelled {
                    var matched = perRoot.flatMap { $0 ?? [] }
                    matched.sort { $0.sizeBytes > $1.sizeBytes }
                    if matched.count > maxResults {
                        matched = Array(matched.prefix(maxResults))
                    }
                    continuation.yield(
                        LargeFileScanProgress(
                            currentPath: "",
                            scannedFiles: counters.withLock { $0.scanned },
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

    /// Walks one search folder and returns its files of at least `minSize`. Only those files,
    /// and the occasional sampled path, are turned into strings.
    private static func walk(
        root: String,
        minSize: UInt64,
        excludeNames: Set<String>,
        skipPackageExtensions: Set<String>,
        counters: LockedValue<(scanned: Int, matched: Int)>,
        onSample: (String) -> Void
    ) -> [LargeFileItem] {
        let cPath = strdup(root)
        defer { free(cPath) }
        var paths: [UnsafeMutablePointer<CChar>?] = [cPath, nil]
        guard let fts = fts_open(&paths, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil) else {
            return []
        }
        defer { fts_close(fts) }

        var matched: [LargeFileItem] = []
        var pendingScanned = 0
        var pendingMatched = 0

        while let entryPtr = fts_read(fts) {
            let info = Int32(entryPtr.pointee.fts_info)

            if info == FTS_D {
                if entryPtr.pointee.fts_level >= 1 {
                    let name = FastDirectoryWalker.entryName(entryPtr)
                    let ext = (name as NSString).pathExtension.lowercased()
                    if excludeNames.contains(name) || (!ext.isEmpty && skipPackageExtensions.contains(ext)) {
                        fts_set(fts, entryPtr, FTS_SKIP)
                    }
                }
                continue
            }

            guard info == FTS_F, let statPtr = entryPtr.pointee.fts_statp else { continue }

            pendingScanned += 1
            let st = statPtr.pointee
            let size = Self.diskSize(from: st)

            if size >= minSize, let pathPtr = entryPtr.pointee.fts_path {
                matched.append(
                    LargeFileItem(
                        path: String(cString: pathPtr),
                        sizeBytes: size,
                        modifiedDate: Date(timeIntervalSince1970: TimeInterval(st.st_mtimespec.tv_sec))
                    )
                )
                pendingMatched += 1
            }

            if pendingScanned & 0xFF == 0 {
                if Task.isCancelled { break }
                let scanned = pendingScanned
                let found = pendingMatched
                counters.withLock { $0.scanned += scanned; $0.matched += found }
                pendingScanned = 0
                pendingMatched = 0
                if let pathPtr = entryPtr.pointee.fts_path {
                    onSample(String(cString: pathPtr))
                }
            }
        }

        let scanned = pendingScanned
        let found = pendingMatched
        counters.withLock { $0.scanned += scanned; $0.matched += found }
        return matched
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
