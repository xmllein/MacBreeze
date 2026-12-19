import CoreKit
import Foundation
import XCTest

/// `TrashRestorer` only moves a file from one path to another, so these tests use a folder
/// that plays the role of the Trash instead of the real one.
final class TrashRestorerTests: XCTestCase {
    private var sandbox: URL!
    private var home: URL!
    private var trash: URL!

    override func setUpWithError() throws {
        sandbox = FileManager.default.temporaryDirectory
            .appendingPathComponent("macbreeze_restore_\(UUID().uuidString)")
        home = sandbox.appendingPathComponent("home")
        trash = sandbox.appendingPathComponent("trash")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: sandbox)
    }

    func testPutsTrashedItemBack() throws {
        let original = home.appendingPathComponent("movie.mov")
        let trashed = trash.appendingPathComponent("movie.mov")
        try Data(repeating: 1, count: 64).write(to: trashed)

        let result = TrashRestorer.restore([TrashedItem(originalPath: original.path, trashedPath: trashed.path)])

        XCTAssertEqual(result.restoredPaths, [original.path])
        XCTAssertTrue(result.failedPaths.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: original.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: trashed.path))
    }

    func testRestoresFolders() throws {
        let original = home.appendingPathComponent("Project")
        let trashed = trash.appendingPathComponent("Project 2")
        try FileManager.default.createDirectory(at: trashed, withIntermediateDirectories: true)
        try Data(repeating: 2, count: 16).write(to: trashed.appendingPathComponent("a.txt"))

        let result = TrashRestorer.restore([TrashedItem(originalPath: original.path, trashedPath: trashed.path)])

        XCTAssertEqual(result.restoredPaths, [original.path])
        XCTAssertTrue(FileManager.default.fileExists(atPath: original.appendingPathComponent("a.txt").path))
    }

    func testNeverOverwritesANewFileAtTheOriginalPath() throws {
        let original = home.appendingPathComponent("notes.txt")
        let trashed = trash.appendingPathComponent("notes.txt")
        try Data("old".utf8).write(to: trashed)
        try Data("new".utf8).write(to: original)

        let result = TrashRestorer.restore([TrashedItem(originalPath: original.path, trashedPath: trashed.path)])

        XCTAssertEqual(result.failedPaths, [original.path])
        XCTAssertEqual(try String(contentsOf: original, encoding: .utf8), "new")
        XCTAssertTrue(FileManager.default.fileExists(atPath: trashed.path))
    }

    func testFailsWhenTheItemIsNoLongerInTheTrash() {
        let original = home.appendingPathComponent("gone.zip")
        let trashed = trash.appendingPathComponent("gone.zip")

        let result = TrashRestorer.restore([TrashedItem(originalPath: original.path, trashedPath: trashed.path)])

        XCTAssertEqual(result.failedPaths, [original.path])
        XCTAssertTrue(result.restoredPaths.isEmpty)
    }

    func testFailsWhenTheOriginalFolderIsGone() throws {
        let original = home.appendingPathComponent("Removed/file.bin")
        let trashed = trash.appendingPathComponent("file.bin")
        try Data(repeating: 3, count: 8).write(to: trashed)

        let result = TrashRestorer.restore([TrashedItem(originalPath: original.path, trashedPath: trashed.path)])

        XCTAssertEqual(result.failedPaths, [original.path])
        XCTAssertTrue(FileManager.default.fileExists(atPath: trashed.path))
    }

    func testReportsEachItemOfABatch() throws {
        let keptOriginal = home.appendingPathComponent("a.dmg")
        let keptTrashed = trash.appendingPathComponent("a.dmg")
        try Data(repeating: 4, count: 8).write(to: keptTrashed)
        let missingOriginal = home.appendingPathComponent("b.dmg")
        let missingTrashed = trash.appendingPathComponent("b.dmg")

        let result = TrashRestorer.restore([
            TrashedItem(originalPath: keptOriginal.path, trashedPath: keptTrashed.path),
            TrashedItem(originalPath: missingOriginal.path, trashedPath: missingTrashed.path),
        ])

        XCTAssertEqual(result.restoredPaths, [keptOriginal.path])
        XCTAssertEqual(result.failedPaths, [missingOriginal.path])
    }
}
