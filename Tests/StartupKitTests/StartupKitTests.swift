import Foundation
import StartupKit
import XCTest

final class StartupKitTests: XCTestCase {
    func testStartupManagerScansAndTogglesUserLaunchAgent() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("StartupTest-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: tempRoot) }

        let userAgents = tempRoot.appendingPathComponent("UserAgents")
        let emptyDir = tempRoot.appendingPathComponent("Empty")
        try fm.createDirectory(at: userAgents, withIntermediateDirectories: true)
        try fm.createDirectory(at: emptyDir, withIntermediateDirectories: true)

        let plistURL = userAgents.appendingPathComponent("com.example.sync.plist")
        let plistDict: [String: Any] = [
            "Label": "com.example.sync",
            "ProgramArguments": ["/Applications/SyncApp.app/Contents/MacOS/SyncApp"],
            "RunAtLoad": true,
            "Disabled": false,
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: plistDict, format: .xml, options: 0)
        try data.write(to: plistURL)

        let manager = StartupManager(
            userAgentsDirectory: userAgents.path,
            systemAgentsDirectory: emptyDir.path,
            systemDaemonsDirectory: emptyDir.path,
            useLaunchctl: false
        )

        let items = manager.scanAll()
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items[0].displayName, "SyncApp")
        XCTAssertTrue(items[0].isEnabled)
        XCTAssertTrue(items[0].isEditable)

        let disabled = try manager.setEnabled(false, for: items[0])
        XCTAssertFalse(disabled.isEnabled)

        let rescanned = manager.scanAll()
        XCTAssertEqual(rescanned.count, 1)
        XCTAssertFalse(rescanned[0].isEnabled)
    }
}
