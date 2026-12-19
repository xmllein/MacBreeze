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

    func testCleanCountsWhatAFolderLostBeforeItFailed() async throws {
        let root = try makeTempDir("partial")
        let locked = root.appendingPathComponent("com.example.app/locked")
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path)
            try? FileManager.default.removeItem(at: root)
        }

        let loose = root.appendingPathComponent("com.example.app/cache.bin")
        let held = locked.appendingPathComponent("held.bin")
        for url in [loose, held] { try write(url) }

        let result = await scanSelected(makeRule(path: root.path))
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: locked.path)

        let summary = await JunkCleaner().clean(results: [result])
        let folder = root.appendingPathComponent("com.example.app").path
        let left = FastDirectoryWalker.scanDirectory(at: folder, maxTopEntries: 0).totalBytes

        XCTAssertTrue(FileManager.default.fileExists(atPath: held.path))
        XCTAssertEqual(summary.failedPaths, [folder])
        XCTAssertEqual(summary.removedCount, 0)
        XCTAssertEqual(summary.freedBytes, result.totalBytes - left)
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

    func testExcludedItemIsKeptAndMatchesListedItems() async throws {
        let root = try makeTempDir("exclude")
        defer { try? FileManager.default.removeItem(at: root) }

        let big = root.appendingPathComponent("big/cache.bin")
        let keep = root.appendingPathComponent("keep/cache.bin")
        let loose = root.appendingPathComponent("loose.tmp")
        try write(big, bytes: 64 * 1024)
        try write(keep, bytes: 16 * 1024)
        try write(loose, bytes: 4096)

        let result = await scanSelected(makeRule(path: root.path))
        let items = JunkCleaner.itemsToRemove(for: result.rule)
        XCTAssertEqual(items.map { URL(fileURLWithPath: $0.path).lastPathComponent }, ["big", "keep", "loose.tmp"])

        let keepPath = try XCTUnwrap(items.first { $0.path.hasSuffix("/keep") }).path
        let summary = await JunkCleaner().clean(results: [result], excludedPaths: [keepPath])

        let fm = FileManager.default
        XCTAssertTrue(fm.fileExists(atPath: keep.path))
        XCTAssertFalse(fm.fileExists(atPath: big.path))
        XCTAssertFalse(fm.fileExists(atPath: loose.path))
        XCTAssertEqual(summary.removedCount, 2)
        XCTAssertFalse(summary.wasCancelled)
    }

    func testCleanReportsProgressForEveryItem() async throws {
        let root = try makeTempDir("progress")
        defer { try? FileManager.default.removeItem(at: root) }

        for index in 0..<5 {
            try write(root.appendingPathComponent("item_\(index)/cache.bin"), bytes: 1024)
        }

        let result = await scanSelected(makeRule(path: root.path))
        let recorder = ProgressRecorder()
        _ = await JunkCleaner().clean(results: [result]) { recorder.append($0) }

        let removing = recorder.events.filter { $0.phase == .removing }
        XCTAssertEqual(removing.map(\.completed), [1, 2, 3, 4, 5])
        XCTAssertEqual(removing.last?.total, 5)
        XCTAssertEqual(removing.last?.fraction, 1)
        XCTAssertTrue(recorder.events.contains { $0.phase == .preparing })
    }

    func testItemKeptInOneRuleSurvivesOverlappingRule() async throws {
        let root = try makeTempDir("overlap")
        defer { try? FileManager.default.removeItem(at: root) }

        let kept = root.appendingPathComponent("com.example.app/keep.db")
        let removed = root.appendingPathComponent("com.example.app/cache.bin")
        let other = root.appendingPathComponent("com.other.app/cache.bin")
        for url in [kept, removed, other] { try write(url) }

        // One rule covers the whole folder, another only the app's subfolder.
        let parentResult = await scanSelected(makeRule(path: root.path))
        let appResult = await scanSelected(makeRule(path: root.appendingPathComponent("com.example.app").path))
        let keptPath = try XCTUnwrap(JunkCleaner.itemsToRemove(for: appResult.rule).first { $0.path.hasSuffix("/keep.db") }).path

        _ = await JunkCleaner().clean(results: [parentResult, appResult], excludedPaths: [keptPath])

        let fm = FileManager.default
        XCTAssertTrue(fm.fileExists(atPath: kept.path))
        XCTAssertFalse(fm.fileExists(atPath: removed.path))
        XCTAssertFalse(fm.fileExists(atPath: other.path))
    }

    func testCancelledCleanRemovesNothingNotYetReached() async throws {
        let root = try makeTempDir("cancel")
        defer { try? FileManager.default.removeItem(at: root) }

        let file = root.appendingPathComponent("item/cache.bin")
        try write(file)
        let result = await scanSelected(makeRule(path: root.path))

        // Cancel from inside the task so it is already cancelled when the clean starts.
        let summary = await Task { () -> CleanSummary in
            withUnsafeCurrentTask { $0?.cancel() }
            return await JunkCleaner().clean(results: [result])
        }.value

        XCTAssertTrue(summary.wasCancelled)
        XCTAssertEqual(summary.removedCount, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    }
}

private final class ProgressRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [CleanProgress] = []

    func append(_ progress: CleanProgress) {
        lock.lock()
        storage.append(progress)
        lock.unlock()
    }

    var events: [CleanProgress] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }
}
