import CoreKit
import CryptoKit
import Darwin
import Foundation

/// High-speed 3-stage duplicate file finder (Size -> 4KB head/tail SHA256 -> Full streaming SHA256).
/// Uses POSIX fts_open for minimal memory overhead and skips system/app bundle internals.
public final class DuplicateFileScanner: Sendable {
    public let minSizeBytes: UInt64
    public let scanRoots: [String]
    public let keepStrategy: DuplicateKeepStrategy

    private static let skippedDirectoryNames: Set<String> = [
        ".Trash", ".git", ".svn", ".hg", "node_modules", ".build", "DerivedData",
        "Pods", ".venv", "venv", "__pycache__", "Library", ".npm", ".cache",
    ]

    private static let skippedBundleExtensions: Set<String> = [
        "app", "framework", "bundle", "kext", "plugin", "xpc",
        "photoslibrary", "musiclibrary", "tvlibrary", "fcpbundle", "xcodeproj", "xcworkspace",
    ]

    public static func defaultUserRoots() -> [String] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return [
            home + "/Downloads",
            home + "/Desktop",
            home + "/Documents",
            home + "/Movies",
            home + "/Pictures",
            home + "/Music",
        ].filter { FileManager.default.fileExists(atPath: $0) }
    }

    public init(
        minSizeBytes: UInt64 = 100 * 1024,
        scanRoots: [String]? = nil,
        keepStrategy: DuplicateKeepStrategy = .keepNewest
    ) {
        self.minSizeBytes = minSizeBytes
        self.scanRoots = scanRoots ?? Self.defaultUserRoots()
        self.keepStrategy = keepStrategy
    }

    public func scan() -> AsyncStream<DuplicateScanProgress> {
        let roots = self.scanRoots
        let minSize = self.minSizeBytes
        let strategy = self.keepStrategy

        return AsyncStream { continuation in
            let task = Task.detached(priority: .utility) {
                var sizeBuckets: [UInt64: [FileCandidate]] = [:]
                var scannedCount = 0

                // Stage 1: Fast POSIX fts_open walk & group by exact logical size
                for root in roots {
                    if Task.isCancelled { break }
                    Self.walkDirectory(
                        rootPath: root,
                        minSizeBytes: minSize,
                        sizeBuckets: &sizeBuckets,
                        scannedCount: &scannedCount
                    ) { samplePath, count in
                        continuation.yield(
                            DuplicateScanProgress(
                                stage: .walking,
                                currentPath: samplePath,
                                scannedFiles: count,
                                candidateGroups: 0,
                                groups: [],
                                isFinished: false
                            )
                        )
                    }
                }

                if Task.isCancelled {
                    continuation.finish()
                    return
                }

                let sizeCandidates = sizeBuckets.values.filter { $0.count > 1 }
                sizeBuckets.removeAll(keepingCapacity: false)

                // Stage 2: Partial hash (first 4KB + last 4KB + file size)
                var partialBuckets: [String: [FileCandidate]] = [:]
                var checkedPartial = 0

                for bucket in sizeCandidates {
                    if Task.isCancelled { break }
                    for candidate in bucket {
                        if Task.isCancelled { break }
                        if let pHash = Self.partialHash(path: candidate.path, size: candidate.sizeBytes) {
                            partialBuckets[pHash, default: []].append(candidate)
                        }
                        checkedPartial += 1
                        if checkedPartial % 32 == 0 {
                            continuation.yield(
                                DuplicateScanProgress(
                                    stage: .partialHash,
                                    currentPath: candidate.path,
                                    scannedFiles: scannedCount,
                                    candidateGroups: sizeCandidates.count,
                                    groups: [],
                                    isFinished: false
                                )
                            )
                        }
                    }
                }

                if Task.isCancelled {
                    continuation.finish()
                    return
                }

                let partialCandidates = partialBuckets.values.filter { $0.count > 1 }
                partialBuckets.removeAll(keepingCapacity: false)

                // Stage 3: Full streaming SHA256 verification
                var fullBuckets: [String: [FileCandidate]] = [:]
                var checkedFull = 0

                for bucket in partialCandidates {
                    if Task.isCancelled { break }
                    for candidate in bucket {
                        if Task.isCancelled { break }
                        if let fHash = Self.fullSHA256(path: candidate.path) {
                            fullBuckets[fHash, default: []].append(candidate)
                        }
                        checkedFull += 1
                        if checkedFull % 8 == 0 {
                            continuation.yield(
                                DuplicateScanProgress(
                                    stage: .fullHash,
                                    currentPath: candidate.path,
                                    scannedFiles: scannedCount,
                                    candidateGroups: partialCandidates.count,
                                    groups: [],
                                    isFinished: false
                                )
                            )
                        }
                    }
                }

                if Task.isCancelled {
                    continuation.finish()
                    return
                }

                var groups: [DuplicateGroup] = []
                for (hash, candidates) in fullBuckets where candidates.count > 1 {
                    let size = candidates[0].sizeBytes
                    let items = candidates.map {
                        DuplicateFileItem(
                            path: $0.path,
                            sizeBytes: $0.sizeBytes,
                            modifiedDate: $0.modifiedDate,
                            isSelected: false
                        )
                    }
                    var group = DuplicateGroup(sha256: hash, fileSizeBytes: size, files: items)
                    group.applyKeepStrategy(strategy)
                    groups.append(group)
                }

                groups.sort { lhs, rhs in
                    if lhs.reclaimableBytes == rhs.reclaimableBytes {
                        return lhs.files.count > rhs.files.count
                    }
                    return lhs.reclaimableBytes > rhs.reclaimableBytes
                }

                continuation.yield(
                    DuplicateScanProgress(
                        stage: .finished,
                        currentPath: "",
                        scannedFiles: scannedCount,
                        candidateGroups: groups.count,
                        groups: groups,
                        isFinished: true
                    )
                )
                continuation.finish()
            }

            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    public static func trashFiles(_ items: [DuplicateFileItem]) -> DuplicateTrashSummary {
        let fm = FileManager.default
        var removedCount = 0
        var freedBytes: UInt64 = 0
        var failedPaths: [String] = []
        var trashedItems: [TrashedItem] = []

        for item in items {
            guard PathSafetyGuard.isSafeUserPath(item.path) else {
                failedPaths.append(item.path)
                continue
            }
            let url = URL(fileURLWithPath: item.path)
            do {
                var resultingURL: NSURL?
                try fm.trashItem(at: url, resultingItemURL: &resultingURL)
                if let trashedPath = resultingURL?.path {
                    trashedItems.append(TrashedItem(originalPath: item.path, trashedPath: trashedPath))
                }
                removedCount += 1
                freedBytes &+= item.sizeBytes
            } catch {
                failedPaths.append(item.path)
            }
        }

        return DuplicateTrashSummary(
            removedCount: removedCount,
            freedBytes: freedBytes,
            failedPaths: failedPaths,
            trashedItems: trashedItems
        )
    }

    // MARK: - Internals

    private struct FileCandidate {
        let path: String
        let sizeBytes: UInt64
        let modifiedDate: Date
        let inode: UInt64
    }

    private static func walkDirectory(
        rootPath: String,
        minSizeBytes: UInt64,
        sizeBuckets: inout [UInt64: [FileCandidate]],
        scannedCount: inout Int,
        onProgress: (String, Int) -> Void
    ) {
        let cPath = strdup(rootPath)
        defer { free(cPath) }
        var paths: [UnsafeMutablePointer<CChar>?] = [cPath, nil]

        guard let fts = fts_open(&paths, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil) else {
            return
        }
        defer { fts_close(fts) }

        var seenInodes = Set<UInt64>()

        while let entryPtr = fts_read(fts) {
            if Task.isCancelled { break }
            let entry = entryPtr.pointee
            let info = Int32(entry.fts_info)

            if info == FTS_D {
                if entry.fts_level >= 1, let pathPtr = entry.fts_path {
                    let fullPath = String(cString: pathPtr)
                    let name = (fullPath as NSString).lastPathComponent
                    let ext = (name as NSString).pathExtension.lowercased()
                    if name.hasPrefix(".") || skippedDirectoryNames.contains(name) || skippedBundleExtensions.contains(ext) {
                        fts_set(fts, entryPtr, FTS_SKIP)
                        continue
                    }
                }
                continue
            }

            guard info == FTS_F, let pathPtr = entry.fts_path, let statPtr = entry.fts_statp else {
                continue
            }

            let st = statPtr.pointee
            let logicalSize = UInt64(max(0, st.st_size))
            scannedCount += 1

            let fullPath = String(cString: pathPtr)
            if scannedCount % 256 == 0 {
                onProgress(fullPath, scannedCount)
            }

            guard logicalSize >= minSizeBytes else { continue }

            // Skip hard links pointing to the exact same inode (already deduplicated on disk)
            let inodeKey = (UInt64(st.st_dev) << 32) ^ UInt64(st.st_ino)
            if !seenInodes.insert(inodeKey).inserted {
                continue
            }

            let name = (fullPath as NSString).lastPathComponent
            if name.hasPrefix(".") { continue }

            let mtime = Date(timeIntervalSince1970: TimeInterval(st.st_mtimespec.tv_sec))
            sizeBuckets[logicalSize, default: []].append(
                FileCandidate(path: fullPath, sizeBytes: logicalSize, modifiedDate: mtime, inode: inodeKey)
            )
        }
    }

    static func partialHash(path: String, size: UInt64) -> String? {
        let chunkSize = 4096
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }

        var hasher = SHA256()
        var sizeLE = size.littleEndian
        withUnsafeBytes(of: &sizeLE) { hasher.update(bufferPointer: $0) }

        guard let head = try? handle.read(upToCount: chunkSize), !head.isEmpty else {
            return nil
        }
        hasher.update(data: head)

        if size > UInt64(chunkSize) {
            let tailOffset = size - UInt64(chunkSize)
            if (try? handle.seek(toOffset: tailOffset)) != nil,
               let tail = try? handle.read(upToCount: chunkSize) {
                hasher.update(data: tail)
            }
        }

        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func fullSHA256(path: String) -> String? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }

        var hasher = SHA256()
        let bufferSize = 64 * 1024

        while true {
            let chunk: Data? = autoreleasepool {
                try? handle.read(upToCount: bufferSize)
            }
            guard let data = chunk, !data.isEmpty else { break }
            hasher.update(data: data)
        }

        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
