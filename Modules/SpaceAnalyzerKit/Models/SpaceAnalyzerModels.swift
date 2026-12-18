import Foundation

public struct SpaceNode: Identifiable, Sendable, Equatable, Hashable {
    public let id: String
    public let name: String
    public let path: String
    public let sizeBytes: UInt64
    public let fileCount: Int
    public let isDirectory: Bool
    public let children: [SpaceNode]

    public init(
        name: String,
        path: String,
        sizeBytes: UInt64,
        fileCount: Int,
        isDirectory: Bool,
        children: [SpaceNode] = []
    ) {
        self.id = path
        self.name = name
        self.path = path
        self.sizeBytes = sizeBytes
        self.fileCount = fileCount
        self.isDirectory = isDirectory
        self.children = children
    }

    public struct RemovalResult: Sendable, Equatable {
        public let node: SpaceNode
        public let removedBytes: UInt64
        public let removedFiles: Int
        public let didRemove: Bool
    }

    /// Returns an updated tree with the descendant matching `targetPath` removed and all ancestor
    /// byte sizes / file counts decremented in memory without re-scanning disk.
    /// Returns `nil` if `self.path == targetPath`.
    public func removingNode(atPath targetPath: String) -> RemovalResult? {
        if path == targetPath {
            return nil
        }

        var didRemove = false
        var deltaBytes: UInt64 = 0
        var deltaFiles = 0
        var updatedChildren: [SpaceNode] = []
        updatedChildren.reserveCapacity(children.count)

        for child in children {
            if !didRemove, child.path == targetPath {
                didRemove = true
                deltaBytes = child.sizeBytes
                deltaFiles = child.isDirectory ? child.fileCount : max(1, child.fileCount)
            } else if !didRemove, let sub = child.removingNode(atPath: targetPath), sub.didRemove {
                didRemove = true
                deltaBytes = sub.removedBytes
                deltaFiles = sub.removedFiles
                updatedChildren.append(sub.node)
            } else {
                updatedChildren.append(child)
            }
        }

        guard didRemove else {
            return RemovalResult(node: self, removedBytes: 0, removedFiles: 0, didRemove: false)
        }

        updatedChildren.sort { $0.sizeBytes > $1.sizeBytes }
        let rebuilt = SpaceNode(
            name: name,
            path: path,
            sizeBytes: sizeBytes >= deltaBytes ? sizeBytes - deltaBytes : 0,
            fileCount: max(0, fileCount - deltaFiles),
            isDirectory: isDirectory,
            children: updatedChildren
        )
        return RemovalResult(node: rebuilt, removedBytes: deltaBytes, removedFiles: deltaFiles, didRemove: true)
    }

    /// Finds a node matching `targetPath` within this subtree (used to refresh breadcrumb stacks).
    public func findNode(atPath targetPath: String) -> SpaceNode? {
        if path == targetPath { return self }
        for child in children {
            if let found = child.findNode(atPath: targetPath) {
                return found
            }
        }
        return nil
    }
}

public struct SpaceScanProgress: Sendable {
    public let currentPath: String
    public let scannedFiles: Int
    public let scannedBytes: UInt64
    public let rootNode: SpaceNode?
    public let isFinished: Bool

    public init(
        currentPath: String,
        scannedFiles: Int,
        scannedBytes: UInt64,
        rootNode: SpaceNode? = nil,
        isFinished: Bool = false
    ) {
        self.currentPath = currentPath
        self.scannedFiles = scannedFiles
        self.scannedBytes = scannedBytes
        self.rootNode = rootNode
        self.isFinished = isFinished
    }
}
