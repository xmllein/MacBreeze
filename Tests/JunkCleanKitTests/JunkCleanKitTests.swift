import CoreKit
import JunkCleanKit
import XCTest

final class JunkCleanKitTests: XCTestCase {
    func testLoadModularBuiltInRules() throws {
        let rules = try RuleLoader.loadDefaultRules(includeUserOverrides: false)
        XCTAssertGreaterThanOrEqual(rules.count, 10)
        XCTAssertTrue(rules.contains { $0.category == .system })
        XCTAssertTrue(rules.contains { $0.category == .application })
        XCTAssertTrue(rules.contains { $0.category == .browser })
    }

    func testDryRunCleanDoesNotDeleteFiles() async throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("macbreeze_dryrun_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let fileURL = tmpDir.appendingPathComponent("cache.tmp")
        try Data(repeating: 0x01, count: 4096).write(to: fileURL)

        let dummyRule = CleanerRule(
            id: "test_rule",
            category: .system,
            name: "Test",
            description: "Test",
            riskLevel: .recommended,
            requiresRoot: false,
            paths: [tmpDir.path],
            excludeSubpaths: nil,
            onlyExtensions: nil
        )
        let entry = ScannedEntry(path: fileURL.path, sizeBytes: 4096, isDirectory: false)
        let scanResult = RuleScanResult(rule: dummyRule, totalBytes: 4096, fileCount: 1, topEntries: [entry])

        let summary = await JunkCleaner().clean(results: [scanResult], dryRun: true)
        XCTAssertTrue(summary.isDryRun)
        XCTAssertEqual(summary.removedCount, 1)
        XCTAssertEqual(summary.freedBytes, 4096)
        XCTAssertTrue(FileManager.default.fileExists(atPath: fileURL.path))
    }

    func testQuickEstimateDeduplicatesOverlappingPaths() async throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("macbreeze_dedup_\(UUID().uuidString)")
        let subDir = tmpDir.appendingPathComponent("Google/Chrome")
        try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        try Data(repeating: 0x11, count: 8192).write(to: tmpDir.appendingPathComponent("root.cache"))
        try Data(repeating: 0x22, count: 16384).write(to: subDir.appendingPathComponent("chrome.cache"))

        let parentNoExclude = CleanerRule(
            id: "parent",
            category: .system,
            name: "Parent",
            description: "Parent",
            riskLevel: .recommended,
            requiresRoot: false,
            paths: [tmpDir.path, subDir.path],
            excludeSubpaths: nil,
            onlyExtensions: nil
        )
        let childRule = CleanerRule(
            id: "child",
            category: .browser,
            name: "Child",
            description: "Child",
            riskLevel: .recommended,
            requiresRoot: false,
            paths: [subDir.path],
            excludeSubpaths: nil,
            onlyExtensions: nil
        )

        let expected = FastDirectoryWalker.scanDirectory(at: tmpDir.path).totalBytes
        let estimated = await JunkScanner().quickEstimateBytes(rules: [parentNoExclude, childRule])
        XCTAssertEqual(estimated, expected)

        let parentWithExclude = CleanerRule(
            id: "parent_ex",
            category: .system,
            name: "ParentEx",
            description: "ParentEx",
            riskLevel: .recommended,
            requiresRoot: false,
            paths: [tmpDir.path],
            excludeSubpaths: ["Google/Chrome"],
            onlyExtensions: nil
        )
        let estimatedWithExclude = await JunkScanner().quickEstimateBytes(rules: [parentWithExclude, childRule])
        XCTAssertEqual(estimatedWithExclude, expected)
    }
}
