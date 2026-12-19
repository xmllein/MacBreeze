import Foundation
import PrivacyGuardKit
import XCTest

private final class MockPrivacyProbe: PrivacyHardwareProbing, @unchecked Sendable {
    var nextSnapshot: PrivacySnapshot = .idle

    func probeSnapshot() -> PrivacySnapshot {
        nextSnapshot
    }
}

final class PrivacyGuardKitTests: XCTestCase {
    func testMonitorDetectsTransitionsRecordsEventsAndRespectsGuardSettings() {
        let probe = MockPrivacyProbe()
        let monitor = PrivacyDeviceMonitor(probe: probe)
        let settings = PrivacyGuardSettings(
            cameraGuardEnabled: true,
            microphoneGuardEnabled: false,
            screenGuardEnabled: true,
            highLoadAlertEnabled: false
        )

        // 1. Initial idle poll -> no alerts, no events
        let r1 = monitor.poll(settings: settings)
        XCTAssertFalse(r1.snapshot.anyActive)
        XCTAssertTrue(r1.newlyTriggeredAlerts.isEmpty)
        XCTAssertTrue(r1.events.isEmpty)

        // 2. Camera + Mic turn active -> Camera alert fires (enabled), Mic alert suppressed (disabled), both logged
        let t1 = Date(timeIntervalSince1970: 1_700_000_100)
        probe.nextSnapshot = PrivacySnapshot(
            camera: PrivacyDeviceState(kind: .camera, isActive: true, activeDeviceNames: ["FaceTime HD Camera"], suspectedApps: ["Zoom"], sampledAt: t1),
            microphone: PrivacyDeviceState(kind: .microphone, isActive: true, activeDeviceNames: ["MacBook Pro Microphone"], suspectedApps: ["Zoom"], sampledAt: t1),
            screenRecording: .idle(.screenRecording),
            timestamp: t1
        )
        let r2 = monitor.poll(settings: settings)
        XCTAssertTrue(r2.snapshot.camera.isActive)
        XCTAssertTrue(r2.snapshot.microphone.isActive)
        XCTAssertEqual(r2.newlyTriggeredAlerts.count, 1)
        XCTAssertEqual(r2.newlyTriggeredAlerts.first?.kind, .camera)
        XCTAssertEqual(r2.events.count, 2)
        XCTAssertTrue(r2.events.allSatisfy(\.isOngoing))

        // 3. Steady active poll -> no duplicate alerts
        let r3 = monitor.poll(settings: settings)
        XCTAssertTrue(r3.newlyTriggeredAlerts.isEmpty)

        // 4. Camera stops -> event closed with endedAt
        let t2 = Date(timeIntervalSince1970: 1_700_000_130)
        probe.nextSnapshot = PrivacySnapshot(
            camera: .idle(.camera),
            microphone: PrivacyDeviceState(kind: .microphone, isActive: true, activeDeviceNames: ["MacBook Pro Microphone"], suspectedApps: ["Zoom"], sampledAt: t2),
            screenRecording: .idle(.screenRecording),
            timestamp: t2
        )
        let r4 = monitor.poll(settings: settings)
        let camEvent = r4.events.first(where: { $0.kind == .camera })
        XCTAssertNotNil(camEvent?.endedAt)
        XCTAssertEqual(camEvent?.durationSeconds ?? 0, 30.0, accuracy: 0.1)
    }

    func testPersistedMonitorSharesEventsAcrossInstances() {
        let suite = "com.macbreeze.test.privacy.\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }

        let probeA = MockPrivacyProbe()
        let monitorA = PrivacyDeviceMonitor(probe: probeA, persistToSharedStore: true, storeSuiteName: suite)
        let settings = PrivacyGuardSettings()

        let t1 = Date(timeIntervalSince1970: 1_700_000_500)
        probeA.nextSnapshot = PrivacySnapshot(
            camera: PrivacyDeviceState(kind: .camera, isActive: true, activeDeviceNames: ["Studio Display Camera"], suspectedApps: ["FaceTime"], sampledAt: t1),
            microphone: .idle(.microphone),
            screenRecording: .idle(.screenRecording),
            timestamp: t1
        )
        _ = monitorA.poll(settings: settings)

        // Second monitor (simulating MainApp opening later) reads persisted background events
        let probeB = MockPrivacyProbe()
        let monitorB = PrivacyDeviceMonitor(probe: probeB, persistToSharedStore: true, storeSuiteName: suite)
        let loaded = monitorB.currentEvents()
        XCTAssertEqual(loaded.count, 1)
        XCTAssertEqual(loaded.first?.deviceName, "Studio Display Camera")
        XCTAssertEqual(loaded.first?.suspectedApps, ["FaceTime"])
    }

    func testGuardSettingsKeepStoredChoicesWhenAKeyIsMissing() throws {
        let old = Data(#"{"cameraGuardEnabled":false,"microphoneGuardEnabled":true,"screenGuardEnabled":false}"#.utf8)
        let decoded = try JSONDecoder().decode(PrivacyGuardSettings.self, from: old)
        XCTAssertFalse(decoded.cameraGuardEnabled)
        XCTAssertTrue(decoded.microphoneGuardEnabled)
        XCTAssertFalse(decoded.screenGuardEnabled)
        XCTAssertEqual(decoded.highLoadAlertEnabled, PrivacyGuardSettings().highLoadAlertEnabled)
    }

    func testGuardSettingsSaveAndLoadFromSuite() {
        let suite = "com.macbreeze.tests.privacySettings.\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }

        XCTAssertEqual(PrivacyGuardSettings.load(suiteName: suite), PrivacyGuardSettings())
        let custom = PrivacyGuardSettings(cameraGuardEnabled: false, microphoneGuardEnabled: true, screenGuardEnabled: false, highLoadAlertEnabled: true)
        custom.save(suiteName: suite, broadcast: false)
        XCTAssertEqual(PrivacyGuardSettings.load(suiteName: suite), custom)
    }
}
