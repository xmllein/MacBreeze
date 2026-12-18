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
}
