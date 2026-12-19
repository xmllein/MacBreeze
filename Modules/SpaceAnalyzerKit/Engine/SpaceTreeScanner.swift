import CoreKit
import Darwin
import Foundation

/// High-speed POSIX fts_open() disk space tree analyzer with bounded memory footprint.
public struct SpaceTreeScanner: Sendable {
    public let maxDepth: Int
    public let maxChildrenPerNode: Int
    public let excludeDirectoryNames: Set<String>

    public init(
        maxDepth: Int = 4,
        maxChildrenPerNode: Int = 40,
        excludeDirectoryNames: Set<String> = [".Trash", "CloudStorage", "Mobile Documents"]
    ) {
        self.maxDepth = max(1, maxDepth)
        self.maxChildrenPerNode = max(5, maxChildrenPerNode)
        self.excludeDirectoryNames = excludeDirectoryNames
    }

    public func scan(rootPath: String) -> AsyncStream<SpaceScanProgress> {
        let maxDepth = self.maxDepth
        let maxChildren = self.maxChildrenPerNode
        let excludeNames = self.excludeDirectoryNames

        return AsyncStream { continuation in
            let task = Task.detached(priority: .userInitiated) {
                let normalizedRoot = (rootPath as NSString).standardizingPath
                let rootClean = normalizedRoot.hasSuffix("/") && normalizedRoot.count > 1
                    ? String(normalizedRoot.dropLast())
                    : normalizedRoot

                let throttle = ProgressThrottle(interval: 0.05)
                let result = Self.buildTree(
                    rootPath: rootClean,
                    maxDepth: maxDepth,
                    maxChildren: maxChildren,
                    excludeNames: excludeNames,
                    onProgress: { path, files, bytes in
                        guard throttle.shouldEmit() else { return }
                        continuation.yield(
                            SpaceScanProgress(
                                currentPath: path,
                                scannedFiles: files,
                                scannedBytes: bytes,
                                rootNode: nil,
                                isFinished: false
                            )
                        )
                    }
                )

                if !Task.isCancelled {
                    continuation.yield(
                        SpaceScanProgress(
                            currentPath: rootClean,
                            scannedFiles: result.fileCount,
                            scannedBytes: result.sizeBytes,
                            rootNode: result,
                            isFinished: true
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

    /// Synchronous scan helper useful for tests and single-directory drill-downs.
    public func scanSync(rootPath: String) -> SpaceNode {
        let normalizedRoot = (rootPath as NSString).standardizingPath
        let rootClean = normalizedRoot.hasSuffix("/") && normalizedRoot.count > 1
            ? String(normalizedRoot.dropLast())
            : normalizedRoot
        return Self.buildTree(
            rootPath: rootClean,
            maxDepth: maxDepth,
            maxChildren: maxChildrenPerNode,
            excludeNames: excludeDirectoryNames,
            onProgress: nil
        )
    }

    /// Moves the item at `path` to the Trash and returns where it went, if macOS says.
    @discardableResult
    public static func trashNode(at path: String) throws -> TrashedItem? {
        guard PathSafetyGuard.isSafeTrashTarget(path) else {
            throw NSError(
                domain: "SpaceTreeScanner",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: String(localized: "安全拦截：禁止删除系统或受保护的根目录")]
            )
        }
        var resultingURL: NSURL?
        try FileManager.default.trashItem(at: URL(fileURLWithPath: path), resultingItemURL: &resultingURL)
        return resultingURL?.path.map { TrashedItem(originalPath: path, trashedPath: $0) }
    }

    /// A directory that fts is currently inside. Its children are kept only down to `maxDepth`,
    /// and only the largest `maxChildren` of them survive, so memory stays bounded however
    /// many files the tree holds.
    private struct Frame {
        let path: String?
        let level: Int
        var size: UInt64 = 0
        var files: Int = 0
        var children: [SpaceNode] = []
        /// Once pruned, a child smaller than this can never make the final list.
        var keepThreshold: UInt64 = 0

        init(path: String?, level: Int) {
            self.path = path
            self.level = level
        }

        func wouldKeep(size: UInt64, limit: Int) -> Bool {
            children.count < limit || size >= keepThreshold
        }

        mutating func add(_ node: SpaceNode, limit: Int) {
            guard wouldKeep(size: node.sizeBytes, limit: limit) else { return }
            children.append(node)
            if children.count >= limit * 2 {
                children.sort { $0.sizeBytes > $1.sizeBytes }
                children.removeSubrange(limit...)
                keepThreshold = children[limit - 1].sizeBytes
            }
        }

        func finishedChildren(limit: Int) -> [SpaceNode] {
            Array(children.sorted { $0.sizeBytes > $1.sizeBytes }.prefix(limit))
        }
    }

    /// Builds the tree in one fts pass. Sizes are added to the directory fts is in and rolled
    /// up into its parent when fts leaves it (told apart by `fts_level`), so each file costs a
    /// couple of additions instead of a string split and a dictionary update per level.
    private static func buildTree(
        rootPath: String,
        maxDepth: Int,
        maxChildren: Int,
        excludeNames: Set<String>,
        onProgress: ((String, Int, UInt64) -> Void)?
    ) -> SpaceNode {
        let rootName = rootPath == "/" ? "/" : (rootPath as NSString).lastPathComponent
        var st = stat()
        guard lstat(rootPath, &st) == 0 else {
            return SpaceNode(name: rootName, path: rootPath, sizeBytes: 0, fileCount: 0, isDirectory: true, children: [])
        }

        if (st.st_mode & S_IFMT) == S_IFREG {
            return SpaceNode(
                name: rootName,
                path: rootPath,
                sizeBytes: diskSize(from: st),
                fileCount: 1,
                isDirectory: false,
                children: []
            )
        }

        let cPath = strdup(rootPath)
        defer { free(cPath) }
        var paths: [UnsafeMutablePointer<CChar>?] = [cPath, nil]

        guard let fts = fts_open(&paths, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil) else {
            return SpaceNode(name: rootName, path: rootPath, sizeBytes: 0, fileCount: 0, isDirectory: true, children: [])
        }
        defer { fts_close(fts) }

        var stack: [Frame] = [Frame(path: rootPath, level: 0)]
        var totalFiles = 0
        var totalBytes: UInt64 = 0

        /// Leaves every open directory at `level` or deeper, folding each into its parent.
        func closeFrames(atOrBelow level: Int) {
            while stack.count > 1, let last = stack.last, last.level >= level {
                let frame = stack.removeLast()
                // Folders without a file never show, as before.
                guard frame.files > 0 else { continue }
                let parentIndex = stack.count - 1
                stack[parentIndex].size &+= frame.size
                stack[parentIndex].files += frame.files
                if frame.level <= maxDepth, let path = frame.path {
                    let node = SpaceNode(
                        name: (path as NSString).lastPathComponent,
                        path: path,
                        sizeBytes: frame.size,
                        fileCount: frame.files,
                        isDirectory: true,
                        children: frame.finishedChildren(limit: maxChildren)
                    )
                    stack[parentIndex].add(node, limit: maxChildren)
                }
            }
        }

        while let entryPtr = fts_read(fts) {
            let info = Int32(entryPtr.pointee.fts_info)
            let level = Int(entryPtr.pointee.fts_level)

            if info == FTS_D {
                guard level >= 1 else { continue }
                closeFrames(atOrBelow: level)
                if excludeNames.contains(FastDirectoryWalker.entryName(entryPtr)) {
                    fts_set(fts, entryPtr, FTS_SKIP)
                    continue
                }
                // Only directories that become nodes need their path.
                let path = level <= maxDepth ? entryPtr.pointee.fts_path.map { String(cString: $0) } : nil
                stack.append(Frame(path: path, level: level))
                continue
            }

            guard info == FTS_F || info == FTS_SL || info == FTS_SLNONE,
                  let statPtr = entryPtr.pointee.fts_statp else { continue }

            closeFrames(atOrBelow: level)
            let size = diskSize(from: statPtr.pointee)
            totalFiles += 1
            totalBytes &+= size

            let parentIndex = stack.count - 1
            stack[parentIndex].size &+= size
            stack[parentIndex].files += 1

            if level <= maxDepth,
               stack[parentIndex].wouldKeep(size: size, limit: maxChildren),
               let pathPtr = entryPtr.pointee.fts_path {
                let path = String(cString: pathPtr)
                stack[parentIndex].add(
                    SpaceNode(
                        name: FastDirectoryWalker.entryName(entryPtr),
                        path: path,
                        sizeBytes: size,
                        fileCount: 1,
                        isDirectory: false,
                        children: []
                    ),
                    limit: maxChildren
                )
            }

            if totalFiles & 0xFF == 0 {
                if Task.isCancelled { break }
                if let onProgress, let pathPtr = entryPtr.pointee.fts_path {
                    onProgress(String(cString: pathPtr), totalFiles, totalBytes)
                }
            }
        }

        closeFrames(atOrBelow: 1)
        let root = stack[0]
        return SpaceNode(
            name: rootName,
            path: rootPath,
            sizeBytes: root.size,
            fileCount: root.files,
            isDirectory: true,
            children: root.finishedChildren(limit: maxChildren)
        )
    }

    @inline(__always)
    private static func diskSize(from st: stat) -> UInt64 {
        let allocated = UInt64(max(0, st.st_blocks)) * 512
        let logical = UInt64(max(0, st.st_size))
        return allocated > 0 ? min(allocated, logical) : logical
    }
}
