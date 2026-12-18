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

    private func makeTempDir(_ label: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("macbreeze_\(label)_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func write(_ url: URL, bytes: Int = 4096) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x5A, count: bytes).write(to: url)
    }

    private func makeRule(path: String, excludes: [String]? = nil, onlyExtensions: [String]? = nil) -> CleanerRule {
        CleanerRule(
            id: "rule_\(UUID().uuidString)",
            category: .system,
            name: "Test",
            description: "Test",
            riskLevel: .cautious,
            requiresRoot: false,
            paths: [path],
            excludeSubpaths: excludes,
            onlyExtensions: onlyExtensions
        )
    }

    /// Scans `rule` the same way the app does and returns the selected result.
    private func scanSelected(_ rule: CleanerRule) async -> RuleScanResult {
        var latest: RuleScanResult?
        for await update in JunkScanner().scan(rules: [rule]) {
            if let result = update.latestResult { latest = result }
        }
        var result = latest!
        result.isSelected = true
        return result
    }

    func testCleanWithOnlyExtensionsKeepsSiblingFilesInSubfolders() async throws {
        let root = try makeTempDir("onlyext")
        defer { try? FileManager.default.removeItem(at: root) }

        let topZip = root.appendingPathComponent("installer.zip")
        let nestedZip = root.appendingPathComponent("Project/archive.zip")
        let nestedDoc = root.appendingPathComponent("Project/notes.txt")
        let nestedSource = root.appendingPathComponent("Project/src/main.swift")
        let topDoc = root.appendingPathComponent("report.pdf")
        for url in [topZip, nestedZip, nestedDoc, nestedSource, topDoc] { try write(url) }

        let result = await scanSelected(makeRule(path: root.path, onlyExtensions: ["zip"]))
        let summary = await JunkCleaner().clean(results: [result])

        let fm = FileManager.default
        XCTAssertFalse(fm.fileExists(atPath: topZip.path))
        XCTAssertFalse(fm.fileExists(atPath: nestedZip.path))
        XCTAssertTrue(fm.fileExists(atPath: nestedDoc.path))
        XCTAssertTrue(fm.fileExists(atPath: nestedSource.path))
        XCTAssertTrue(fm.fileExists(atPath: topDoc.path))
        XCTAssertEqual(summary.removedCount, 2)
        XCTAssertEqual(summary.freedBytes, result.totalBytes)
    }

    func testCleanKeepsNestedExcludedSubpath() async throws {
        let root = try makeTempDir("nestedex")
        defer { try? FileManager.default.removeItem(at: root) }

        let chrome = root.appendingPathComponent("Google/Chrome/Default/cache.bin")
        let otherGoogle = root.appendingPathComponent("Google/Drive/cache.bin")
        let topCache = root.appendingPathComponent("com.example.app/cache.bin")
        for url in [chrome, otherGoogle, topCache] { try write(url) }

        let result = await scanSelected(makeRule(path: root.path, excludes: ["Google/Chrome"]))
        let summary = await JunkCleaner().clean(results: [result])

        let fm = FileManager.default
        XCTAssertTrue(fm.fileExists(atPath: chrome.path))
        XCTAssertFalse(fm.fileExists(atPath: otherGoogle.path))
        XCTAssertFalse(fm.fileExists(atPath: topCache.path))
        XCTAssertEqual(summary.freedBytes, result.totalBytes)
    }

    func testCleanRemovesEveryCountedEntryBeyondDisplayCap() async throws {
        let root = try makeTempDir("manychildren")
        defer { try? FileManager.default.removeItem(at: root) }

        for index in 0..<80 {
            try write(root.appendingPathComponent("item_\(index)/cache.bin"), bytes: 1024)
        }

        let result = await scanSelected(makeRule(path: root.path))
        XCTAssertLessThan(result.topEntries.count, 80)

        let summary = await JunkCleaner().clean(results: [result])
        let remaining = try FileManager.default.contentsOfDirectory(atPath: root.path)
        XCTAssertTrue(remaining.isEmpty, "left behind: \(remaining)")
        XCTAssertEqual(summary.removedCount, 80)
        XCTAssertEqual(summary.freedBytes, result.totalBytes)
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
