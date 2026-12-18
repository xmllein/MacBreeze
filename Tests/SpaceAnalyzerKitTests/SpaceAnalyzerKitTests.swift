import Foundation
import SpaceAnalyzerKit
import XCTest

final class SpaceAnalyzerKitTests: XCTestCase {
    func testSpaceTreeScannerBuildsSortedHierarchy() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("SpaceAnalyzerTest-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: tempRoot) }

        let bigDir = tempRoot.appendingPathComponent("BigFolder")
        let smallDir = tempRoot.appendingPathComponent("SmallFolder")
        try fm.createDirectory(at: bigDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: smallDir, withIntermediateDirectories: true)

        try Data(repeating: 1, count: 20_000).write(to: bigDir.appendingPathComponent("a.bin"))
        try Data(repeating: 2, count: 4_000).write(to: smallDir.appendingPathComponent("b.bin"))

        let scanner = SpaceTreeScanner(maxDepth: 3, maxChildrenPerNode: 10)
        let root = scanner.scanSync(rootPath: tempRoot.path)

        XCTAssertEqual(root.fileCount, 2)
        XCTAssertEqual(root.children.count, 2)
        XCTAssertEqual(root.children.first?.name, "BigFolder")
        XCTAssertGreaterThan(root.children[0].sizeBytes, root.children[1].sizeBytes)
    }

    func testRemovingNodeUpdatesAncestorsAndReordersChildren() {
        let bigFile = SpaceNode(name: "movie.mov", path: "/root/Big/movie.mov", sizeBytes: 1000, fileCount: 1, isDirectory: false)
        let smallFile = SpaceNode(name: "note.txt", path: "/root/Big/note.txt", sizeBytes: 100, fileCount: 1, isDirectory: false)
        let bigDir = SpaceNode(name: "Big", path: "/root/Big", sizeBytes: 1100, fileCount: 2, isDirectory: true, children: [bigFile, smallFile])
        let midDir = SpaceNode(name: "Mid", path: "/root/Mid", sizeBytes: 500, fileCount: 1, isDirectory: true)
        let root = SpaceNode(name: "root", path: "/root", sizeBytes: 1600, fileCount: 3, isDirectory: true, children: [bigDir, midDir])

        let result = root.removingNode(atPath: "/root/Big/movie.mov")
        XCTAssertNotNil(result)
        XCTAssertTrue(result?.didRemove == true)
        XCTAssertEqual(result?.removedBytes, 1000)
        XCTAssertEqual(result?.removedFiles, 1)
        XCTAssertEqual(result?.node.sizeBytes, 600)
        XCTAssertEqual(result?.node.fileCount, 2)
        // After removing 1000 bytes from Big (now 100), Mid (500) should sort first
        XCTAssertEqual(result?.node.children.first?.name, "Mid")
        XCTAssertEqual(result?.node.findNode(atPath: "/root/Big")?.sizeBytes, 100)
    }
}
