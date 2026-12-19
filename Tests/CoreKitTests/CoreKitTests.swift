import CoreKit
import XCTest

final class CoreKitTests: XCTestCase {
    func testFastDirectoryWalkerAndExtensionFilter() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("macbreeze_corekit_test_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let fileA = tmpDir.appendingPathComponent("installer.dmg")
        let fileB = tmpDir.appendingPathComponent("notes.txt")
        try Data(repeating: 0xAB, count: 8192).write(to: fileA)
        try Data(repeating: 0xCD, count: 4096).write(to: fileB)

        let allSummary = FastDirectoryWalker.scanDirectory(at: tmpDir.path)
        XCTAssertEqual(allSummary.fileCount, 2)
        XCTAssertGreaterThan(allSummary.totalBytes, 0)

        let dmgOnly = FastDirectoryWalker.scanDirectory(at: tmpDir.path, onlyExtensions: ["dmg"])
        XCTAssertEqual(dmgOnly.fileCount, 1)
        XCTAssertEqual(dmgOnly.topEntries.first?.path, fileA.path)

        let nestedDir = tmpDir.appendingPathComponent("Google/Chrome")
        try FileManager.default.createDirectory(at: nestedDir, withIntermediateDirectories: true)
        let nestedFile = nestedDir.appendingPathComponent("cache.bin")
        try Data(repeating: 0xEF, count: 4096).write(to: nestedFile)

        let withoutNested = FastDirectoryWalker.scanDirectory(at: tmpDir.path, excludeSubpaths: ["Google/Chrome"])
        XCTAssertEqual(withoutNested.fileCount, 2)
    }

    func testFastDirectoryWalkerSumsTopLevelChildrenAndSkipsExcludedOnes() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("macbreeze_walker_top_\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }

        let deep = root.appendingPathComponent("Big/a/b/c")
        let small = root.appendingPathComponent("Small")
        let skipped = root.appendingPathComponent("Skipped")
        let empty = root.appendingPathComponent("Empty")
        for dir in [deep, small, skipped, empty] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        try Data(repeating: 1, count: 40_000).write(to: deep.appendingPathComponent("one.bin"))
        try Data(repeating: 2, count: 40_000).write(to: root.appendingPathComponent("Big/two.bin"))
        try Data(repeating: 3, count: 8_000).write(to: small.appendingPathComponent("three.bin"))
        try Data(repeating: 4, count: 90_000).write(to: skipped.appendingPathComponent("four.bin"))
        try Data(repeating: 5, count: 12_000).write(to: root.appendingPathComponent("loose.bin"))

        let summary = FastDirectoryWalker.scanDirectory(at: root.path, excludeSubpaths: ["Skipped"])
        XCTAssertEqual(summary.fileCount, 4)
        XCTAssertEqual(summary.topEntries.map { ($0.path as NSString).lastPathComponent }, ["Big", "loose.bin", "Small"])
        XCTAssertEqual(summary.topEntries.first?.isDirectory, true)
        let bigTotal = FastDirectoryWalker.scanDirectory(at: root.appendingPathComponent("Big").path).totalBytes
        XCTAssertEqual(summary.topEntries.first?.sizeBytes, bigTotal)
        XCTAssertEqual(summary.topEntries.reduce(0) { $0 + $1.sizeBytes }, summary.totalBytes)

        let totalOnly = FastDirectoryWalker.scanDirectory(at: root.path, excludeSubpaths: ["Skipped"], maxTopEntries: 0)
        XCTAssertEqual(totalOnly.totalBytes, summary.totalBytes)
        XCTAssertTrue(totalOnly.topEntries.isEmpty)
    }

    func testOrderedMapKeepsInputOrder() async {
        let input = Array(0..<50)
        let output = await ScanConcurrency.orderedMap(input, width: 4) { value -> Int in
            usleep(UInt32((50 - value) * 100))
            return value * 2
        }
        XCTAssertEqual(output.compactMap { $0 }, input.map { $0 * 2 })
    }

    func testPathSafetyGuardRejectsCriticalPaths() {
        XCTAssertFalse(PathSafetyGuard.isSafeUserPath("/"))
        XCTAssertFalse(PathSafetyGuard.isSafeUserPath("/System/Library"))
        XCTAssertFalse(PathSafetyGuard.isSafeUserPath(FileManager.default.homeDirectoryForCurrentUser.path))
        XCTAssertFalse(PathSafetyGuard.isSafeUserPath(FileManager.default.homeDirectoryForCurrentUser.path + "/Library/Caches"))
        XCTAssertTrue(PathSafetyGuard.isSafeUserPath("/tmp/safe_test_cache_file"))
        XCTAssertTrue(PathSafetyGuard.isSafePrivilegedPath("/Library/Logs/DiagnosticReports/test.ips"))
        XCTAssertFalse(PathSafetyGuard.isSafePrivilegedPath("/etc/passwd"))
    }

    func testByteFormatter() {
        XCTAssertEqual(ByteFormatter.formatBytes(512), "512 B")
        XCTAssertEqual(ByteFormatter.formatBytes(1_000_000), "1 MB")
        XCTAssertEqual(ByteFormatter.formatBytes(1_500_000_000), "1.50 GB")
        XCTAssertEqual(ByteFormatter.formatMemoryBytes(1024 * 1024), "1 MB")
        XCTAssertEqual(ByteFormatter.formatMemoryBytes(1024 * 1024 * 1024), "1.00 GB")
        XCTAssertEqual(ByteFormatter.formatSpeed(2_000), "2.0 K/s")
    }

    func testMenuBarSettingsKeepStoredChoicesWhenAKeyIsMissing() throws {
        // Saved by a version that had no compact mode yet: the stored choices survive and the
        // missing key takes its default, instead of everything resetting.
        let old = Data(#"{"showCPU":false,"showMemory":true,"showNetworkSpeed":false,"showPrivacyIndicator":false}"#.utf8)
        let decoded = try JSONDecoder().decode(MenuBarDisplaySettings.self, from: old)
        XCTAssertEqual(decoded, MenuBarDisplaySettings(showCPU: false, showMemory: true, showNetworkSpeed: false, showPrivacyIndicator: false, compactMode: false))

        let custom = MenuBarDisplaySettings(showCPU: false, showMemory: false, showNetworkSpeed: true, showPrivacyIndicator: true, compactMode: true)
        let roundTrip = try JSONDecoder().decode(MenuBarDisplaySettings.self, from: JSONEncoder().encode(custom))
        XCTAssertEqual(roundTrip, custom)
    }
}
