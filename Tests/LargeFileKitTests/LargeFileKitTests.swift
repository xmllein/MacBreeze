import Foundation
import LargeFileKit
import XCTest

final class LargeFileKitTests: XCTestCase {
    func testLargeFileScannerFiltersThresholdAndCategorizes() async throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("LargeFileTest-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: tempRoot) }

        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        let bigVideo = tempRoot.appendingPathComponent("movie.mp4")
        let bigDmg = tempRoot.appendingPathComponent("installer.dmg")
        let smallTxt = tempRoot.appendingPathComponent("notes.txt")

        try Data(repeating: 0x11, count: 20_000).write(to: bigVideo)
        try Data(repeating: 0x22, count: 12_000).write(to: bigDmg)
        try Data(repeating: 0x33, count: 500).write(to: smallTxt)

        let scanner = LargeFileScanner(minSizeBytes: 8_000)
        var finalItems: [LargeFileItem] = []
        for await progress in scanner.scan(directories: [tempRoot.path]) {
            if progress.isFinished {
                finalItems = progress.items
            }
        }

        XCTAssertEqual(finalItems.count, 2)
        XCTAssertEqual(finalItems[0].name, "movie.mp4")
        XCTAssertEqual(finalItems[0].category, .video)
        XCTAssertEqual(finalItems[1].name, "installer.dmg")
        XCTAssertEqual(finalItems[1].category, .diskImage)
    }
}
