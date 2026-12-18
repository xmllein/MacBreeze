import DuplicateFileKit
import Foundation
import XCTest

final class DuplicateFileKitTests: XCTestCase {
    func testScannerFindsExactDuplicatesAndAppliesKeepStrategy() async throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("DuplicateFileKitTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let sub = tmp.appendingPathComponent("nested")
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)

        let payloadA = Data(repeating: 0x41, count: 12_000)
        let payloadB = Data(repeating: 0x42, count: 12_000)
        // Same head & tail as payloadA, different middle byte -> must NOT be grouped with payloadA
        var payloadFake = payloadA
        payloadFake[6_000] = 0xFF

        let dup1 = tmp.appendingPathComponent("report.pdf")
        let dup2 = sub.appendingPathComponent("report_copy.pdf")
        let unique = tmp.appendingPathComponent("unique.pdf")
        let sameEnds = tmp.appendingPathComponent("same_ends.pdf")

        try payloadA.write(to: dup1)
        try payloadA.write(to: dup2)
        try payloadB.write(to: unique)
        try payloadFake.write(to: sameEnds)

        // Make dup2 newer than dup1
        let older = Date(timeIntervalSince1970: 1_700_000_000)
        let newer = Date(timeIntervalSince1970: 1_700_050_000)
        try FileManager.default.setAttributes([.modificationDate: older], ofItemAtPath: dup1.path)
        try FileManager.default.setAttributes([.modificationDate: newer], ofItemAtPath: dup2.path)

        let scanner = DuplicateFileScanner(
            minSizeBytes: 1_024,
            scanRoots: [tmp.path],
            keepStrategy: .keepNewest
        )

        var groups: [DuplicateGroup] = []
        for await progress in scanner.scan() where progress.isFinished {
            groups = progress.groups
        }

        XCTAssertEqual(groups.count, 1)
        let group = try XCTUnwrap(groups.first)
        XCTAssertEqual(group.files.count, 2)
        XCTAssertEqual(group.reclaimableBytes, 12_000)

        // Newest (dup2) should be kept (isSelected == false); older (dup1) selected for cleanup
        let kept = group.files.filter { !$0.isSelected }
        let selected = group.files.filter { $0.isSelected }
        XCTAssertEqual(kept.count, 1)
        XCTAssertEqual(kept.first?.path, dup2.path)
        XCTAssertEqual(selected.count, 1)
        XCTAssertEqual(selected.first?.path, dup1.path)

        // Verify keepShortestPath switches kept file to dup1
        var mutableGroup = group
        mutableGroup.applyKeepStrategy(.keepShortestPath)
        XCTAssertEqual(mutableGroup.files.first(where: { !$0.isSelected })?.path, dup1.path)
    }
}
