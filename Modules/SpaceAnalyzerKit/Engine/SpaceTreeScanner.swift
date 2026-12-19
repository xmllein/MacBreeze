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

                let result = Self.buildTree(
                    rootPath: rootClean,
                    maxDepth: maxDepth,
                    maxChildren: maxChildren,
                    excludeNames: excludeNames,
                    onProgress: { path, files, bytes in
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

    private struct MutableStats {
        var size: UInt64 = 0
        var files: Int = 0
        var isDir: Bool = true
        var children: Set<String> = []
    }

    private static func buildTree(
        rootPath: String,
        maxDepth: Int,
        maxChildren: Int,
        excludeNames: Set<String>,
        onProgress: ((String, Int, UInt64) -> Void)?
    ) -> SpaceNode {
        var st = stat()
        guard lstat(rootPath, &st) == 0 else {
            return SpaceNode(
                name: (rootPath as NSString).lastPathComponent,
                path: rootPath,
                sizeBytes: 0,
                fileCount: 0,
                isDirectory: true,
                children: []
            )
        }

        if (st.st_mode & S_IFMT) == S_IFREG {
            let size = diskSize(from: st)
            return SpaceNode(
                name: (rootPath as NSString).lastPathComponent,
                path: rootPath,
                sizeBytes: size,
                fileCount: 1,
                isDirectory: false,
                children: []
            )
        }

        let cPath = strdup(rootPath)
        defer { free(cPath) }
        var paths: [UnsafeMutablePointer<CChar>?] = [cPath, nil]

        guard let fts = fts_open(&paths, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil) else {
            return SpaceNode(
                name: (rootPath as NSString).lastPathComponent,
                path: rootPath,
                sizeBytes: 0,
                fileCount: 0,
                isDirectory: true,
                children: []
            )
        }
        defer { fts_close(fts) }

        var nodes: [String: MutableStats] = [rootPath: MutableStats(size: 0, files: 0, isDir: true, children: [])]
        var totalFiles = 0
        var totalBytes: UInt64 = 0
        var tick = 0
        let rootPrefix = rootPath == "/" ? "/" : rootPath + "/"

        while let entryPtr = fts_read(fts) {
            if Task.isCancelled { break }
            let entry = entryPtr.pointee
            let info = Int32(entry.fts_info)

            if info == FTS_D {
                if entry.fts_level >= 1, let pathPtr = entry.fts_path {
                    let fullPath = String(cString: pathPtr)
                    let name = (fullPath as NSString).lastPathComponent
                    if excludeNames.contains(name) {
                        fts_set(fts, entryPtr, FTS_SKIP)
                        continue
                    }
                }
                continue
            }

            guard info == FTS_F || info == FTS_SL || info == FTS_SLNONE else { continue }
            guard let pathPtr = entry.fts_path, let statPtr = entry.fts_statp else { continue }

            let fullPath = String(cString: pathPtr)
            let size = diskSize(from: statPtr.pointee)
            totalFiles += 1
            totalBytes &+= size

            if fullPath.hasPrefix(rootPrefix) {
                let rel = String(fullPath.dropFirst(rootPrefix.count))
                let components = rel.split(separator: "/").map(String.init)
                let limit = min(components.count, maxDepth)

                var rootStat = nodes[rootPath] ?? MutableStats()
                rootStat.size &+= size
                rootStat.files += 1
                nodes[rootPath] = rootStat

                var currentPath = rootPath
                for idx in 0..<limit {
                    let comp = components[idx]
                    let childPath = currentPath == "/" ? "/" + comp : currentPath + "/" + comp
                    let isDir = idx < components.count - 1

                    var parentStat = nodes[currentPath] ?? MutableStats()
                    parentStat.children.insert(childPath)
                    nodes[currentPath] = parentStat

                    var childStat = nodes[childPath] ?? MutableStats(size: 0, files: 0, isDir: isDir, children: [])
                    childStat.size &+= size
                    childStat.files += 1
                    if isDir { childStat.isDir = true }
                    nodes[childPath] = childStat

                    currentPath = childPath
                }
            }

            tick += 1
            if tick % 256 == 0 {
                onProgress?(fullPath, totalFiles, totalBytes)
            }
        }

        return materialize(path: rootPath, nodes: nodes, maxChildren: maxChildren)
    }

    private static func materialize(
        path: String,
        nodes: [String: MutableStats],
        maxChildren: Int
    ) -> SpaceNode {
        let stat = nodes[path] ?? MutableStats()
        let name = path == "/" ? "/" : (path as NSString).lastPathComponent

        var childNodes = stat.children.map { childPath in
            materialize(path: childPath, nodes: nodes, maxChildren: maxChildren)
        }
        childNodes.sort { $0.sizeBytes > $1.sizeBytes }

        if childNodes.count > maxChildren {
            childNodes = Array(childNodes.prefix(maxChildren))
        }

        return SpaceNode(
            name: name,
            path: path,
            sizeBytes: stat.size,
            fileCount: stat.files,
            isDirectory: stat.isDir,
            children: childNodes
        )
    }

    @inline(__always)
    private static func diskSize(from st: stat) -> UInt64 {
        let allocated = UInt64(max(0, st.st_blocks)) * 512
        let logical = UInt64(max(0, st.st_size))
        return allocated > 0 ? min(allocated, logical) : logical
    }
}
