import CoreKit
import Foundation
import UninstallerKit
import XCTest

final class UninstallerKitTests: XCTestCase {
    func testLeftoverScannerFindsMatchingArtifactsAndIgnoresApple() throws {
        let fm = FileManager.default
        let tempHome = fm.temporaryDirectory.appendingPathComponent("UninstallerTest-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: tempHome) }

        let cachesDir = tempHome.appendingPathComponent("Library/Caches/com.acme.WidgetStudio")
        let prefsDir = tempHome.appendingPathComponent("Library/Preferences")
        let applePrefs = prefsDir.appendingPathComponent("com.apple.Finder.plist")
        let appPrefs = prefsDir.appendingPathComponent("com.acme.WidgetStudio.plist")
        let unrelatedDir = tempHome.appendingPathComponent("Library/Application Support/OtherApp")

        try fm.createDirectory(at: cachesDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: prefsDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: unrelatedDir, withIntermediateDirectories: true)

        try Data(repeating: 0xAA, count: 4096).write(to: cachesDir.appendingPathComponent("cache.bin"))
        try Data("plist".utf8).write(to: appPrefs)
        try Data("apple".utf8).write(to: applePrefs)
        try Data("other".utf8).write(to: unrelatedDir.appendingPathComponent("data.bin"))

        let scanner = AppLeftoverScanner(homeDirectory: tempHome.path, includeSystemLibrary: false)
        let leftovers = scanner.scanLeftovers(appName: "WidgetStudio", bundleIdentifier: "com.acme.WidgetStudio")

        XCTAssertEqual(leftovers.count, 2)
        XCTAssertTrue(leftovers.contains { $0.kind == .caches && $0.name == "com.acme.WidgetStudio" })
        XCTAssertTrue(leftovers.contains { $0.kind == .preferences && $0.name == "com.acme.WidgetStudio.plist" })
        XCTAssertFalse(leftovers.contains { $0.name.hasPrefix("com.apple.") })
    }

    func testTrashAppWatcherScansExistingTrashedAppLeftovers() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("TrashWatcherTest-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: tempRoot) }

        let fakeTrash = tempRoot.appendingPathComponent(".Trash")
        let fakeAppContents = fakeTrash.appendingPathComponent("DemoTool.app/Contents")
        let fakeCache = tempRoot.appendingPathComponent("Library/Caches/com.demo.DemoTool")

        try fm.createDirectory(at: fakeAppContents, withIntermediateDirectories: true)
        try fm.createDirectory(at: fakeCache, withIntermediateDirectories: true)

        let plist: [String: Any] = [
            "CFBundleDisplayName": "DemoTool",
            "CFBundleIdentifier": "com.demo.DemoTool",
            "CFBundleShortVersionString": "1.2.0",
        ]
        let plistData = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try plistData.write(to: fakeAppContents.appendingPathComponent("Info.plist"))
        try Data(repeating: 0x42, count: 2048).write(to: fakeCache.appendingPathComponent("blob.dat"))

        let leftoverScanner = AppLeftoverScanner(homeDirectory: tempRoot.path, includeSystemLibrary: false)
        let watcher = TrashAppWatcher(trashDirectory: fakeTrash.path, leftoverScanner: leftoverScanner)

        let alerts = watcher.scanExistingTrashedApps()
        XCTAssertEqual(alerts.count, 1)
        XCTAssertEqual(alerts.first?.appName, "DemoTool")
        XCTAssertEqual(alerts.first?.bundleIdentifier, "com.demo.DemoTool")
        XCTAssertEqual(alerts.first?.leftovers.count, 1)
    }

    func testListInstalledAppsReturnsAppsByNameWithoutSizesAndBundleSizeMeasuresThem() async throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("AppListTest-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: tempRoot) }

        func makeApp(_ folder: String, name: String, bundleID: String, payloadBytes: Int) throws {
            let contents = tempRoot.appendingPathComponent("\(folder).app/Contents")
            try fm.createDirectory(at: contents, withIntermediateDirectories: true)
            let plist: [String: Any] = ["CFBundleName": name, "CFBundleIdentifier": bundleID]
            let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            try data.write(to: contents.appendingPathComponent("Info.plist"))
            try Data(repeating: 0x11, count: payloadBytes).write(to: contents.appendingPathComponent("payload.bin"))
        }
        try makeApp("Zebra", name: "Zebra", bundleID: "com.acme.zebra", payloadBytes: 64 * 1024)
        try makeApp("alpha", name: "alpha", bundleID: "com.acme.alpha", payloadBytes: 1024)
        try makeApp("Notes", name: "Notes", bundleID: "com.apple.Notes", payloadBytes: 1024)

        let scanner = InstalledAppScanner(searchDirectories: [tempRoot.path], excludeAppleApps: true)
        let listed = await scanner.listInstalledApps()

        XCTAssertEqual(listed.map(\.name), ["alpha", "Zebra"])
        XCTAssertTrue(listed.allSatisfy { $0.bundleSizeBytes == 0 })

        let zebra = try XCTUnwrap(listed.last)
        let size = InstalledAppScanner.bundleSize(at: zebra.bundlePath)
        XCTAssertGreaterThanOrEqual(size, 64 * 1024)
        let sized = zebra.withBundleSize(size)
        XCTAssertEqual(sized.bundleSizeBytes, size)
        XCTAssertEqual(sized.id, zebra.id)

        let scanned = await scanner.scanInstalledApps()
        XCTAssertEqual(scanned.first?.name, "Zebra", "scanInstalledApps still sorts largest first")
    }

    func testUninstallSafetyGuardRejectsSystemPaths() {
        XCTAssertFalse(PathSafetyGuard.isSafeUninstallAppPath("/System/Applications/Safari.app"))
        XCTAssertFalse(PathSafetyGuard.isSafeUninstallAppPath("/Applications"))
        XCTAssertTrue(PathSafetyGuard.isSafeUninstallAppPath("/Applications/MyThirdParty.app"))
    }

    // MARK: - Usage classification

    private func app(
        _ name: String,
        lastUsedDaysAgo: Double? = nil,
        addedDaysAgo: Double? = nil,
        isRunning: Bool = false,
        now: Date
    ) -> InstalledApp {
        InstalledApp(
            name: name,
            bundleIdentifier: "com.example.\(name)",
            version: nil,
            bundlePath: "/Applications/\(name).app",
            bundleSizeBytes: 0,
            isRunning: isRunning,
            lastUsedDate: lastUsedDaysAgo.map { now.addingTimeInterval(-$0 * 86_400) },
            dateAdded: addedDaysAgo.map { now.addingTimeInterval(-$0 * 86_400) }
        )
    }

    func testUsageClassifierFlagsNeverOpenedAndDormantApps() {
        let now = Date()
        let neverOpened = app("Trial", addedDaysAgo: 40, now: now)
        let justInstalled = app("New", addedDaysAgo: 2, now: now)
        let dormant = app("Old", lastUsedDaysAgo: 200, addedDaysAgo: 400, now: now)
        let active = app("Daily", lastUsedDaysAgo: 1, addedDaysAgo: 400, now: now)
        let runningWithoutRecord = app("Agent", addedDaysAgo: 400, isRunning: true, now: now)
        let noDates = app("Mystery", now: now)

        XCTAssertEqual(AppUsageClassifier.status(for: neverOpened, now: now), .neverOpened(installedOn: neverOpened.dateAdded!))
        XCTAssertEqual(AppUsageClassifier.status(for: justInstalled, now: now), .recentlyInstalled)
        XCTAssertEqual(AppUsageClassifier.status(for: dormant, now: now), .dormant(lastUsed: dormant.lastUsedDate!))
        XCTAssertEqual(AppUsageClassifier.status(for: active, now: now), .active)
        XCTAssertEqual(AppUsageClassifier.status(for: runningWithoutRecord, now: now), .active)
        XCTAssertEqual(AppUsageClassifier.status(for: noDates, now: now), .unknown)

        XCTAssertTrue(AppUsageClassifier.status(for: neverOpened, now: now).isIdle)
        XCTAssertTrue(AppUsageClassifier.status(for: dormant, now: now).isIdle)
        XCTAssertFalse(AppUsageClassifier.status(for: justInstalled, now: now).isIdle)
        XCTAssertFalse(AppUsageClassifier.status(for: active, now: now).isIdle)
    }

    func testUsageClassifierTrustsNothingWhenSpotlightHasNoLaunchRecords() {
        let now = Date()
        // Spotlight off: no app has a last-used date, so none may be called never opened.
        let apps = [
            app("A", addedDaysAgo: 300, now: now),
            app("B", addedDaysAgo: 30, now: now),
        ]
        let statuses = AppUsageClassifier.statuses(for: apps, now: now)
        XCTAssertEqual(statuses.count, 2)
        XCTAssertTrue(statuses.values.allSatisfy { $0 == .unknown })

        let withRecords = apps + [app("C", lastUsedDaysAgo: 3, addedDaysAgo: 300, now: now)]
        let trusted = AppUsageClassifier.statuses(for: withRecords, now: now)
        XCTAssertEqual(trusted[apps[0].id]?.isIdle, true)
    }
}
