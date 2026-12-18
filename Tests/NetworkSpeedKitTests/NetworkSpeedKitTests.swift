import Foundation
import NetworkSpeedKit
import XCTest

private struct MockSpeedTransport: SpeedTestTransport {
    let ping: PingProbeResult
    let download: SpeedThroughputResult
    let upload: SpeedThroughputResult

    func measurePing() async throws -> PingProbeResult {
        ping
    }

    func measureDownload(onSample: @escaping @Sendable (Double, Double) -> Void) async throws -> SpeedThroughputResult {
        onSample(download.averageMbps * 0.8, 0.5)
        onSample(download.peakMbps, 1.0)
        return download
    }

    func measureUpload(onSample: @escaping @Sendable (Double, Double) -> Void) async throws -> SpeedThroughputResult {
        onSample(upload.averageMbps * 0.9, 0.5)
        onSample(upload.peakMbps, 1.0)
        return upload
    }
}

final class NetworkSpeedKitTests: XCTestCase {
    func testSpeedEngineRunsFullPipelineAndProducesQualityGrade() async throws {
        let transport = MockSpeedTransport(
            ping: PingProbeResult(averagePingMs: 18.5, jitterMs: 2.1, serverName: "Mock Edge"),
            download: SpeedThroughputResult(averageMbps: 245.6, peakMbps: 310.2),
            upload: SpeedThroughputResult(averageMbps: 88.4, peakMbps: 96.0)
        )
        let engine = NetworkSpeedEngine(transport: transport)

        var phases: [SpeedTestPhase] = []
        var finalProgress: SpeedTestProgress?

        for await update in engine.runSpeedTest() {
            phases.append(update.phase)
            if update.phase == .completed {
                finalProgress = update
            }
        }

        XCTAssertTrue(phases.contains(.pinging))
        XCTAssertTrue(phases.contains(.downloading))
        XCTAssertTrue(phases.contains(.uploading))
        XCTAssertEqual(phases.last, .completed)

        let result = try XCTUnwrap(finalProgress)
        XCTAssertEqual(result.pingMs ?? 0, 18.5, accuracy: 0.01)
        XCTAssertEqual(result.jitterMs ?? 0, 2.1, accuracy: 0.01)
        XCTAssertEqual(result.downloadMbps ?? 0, 245.6, accuracy: 0.01)
        XCTAssertEqual(result.uploadMbps ?? 0, 88.4, accuracy: 0.01)
        XCTAssertEqual(result.qualityGrade, .excellent)
        XCTAssertEqual(result.serverName, "Mock Edge")
        XCTAssertEqual(DefaultSpeedTestTransport.computeJitter([10, 14, 12]), 3.0, accuracy: 0.001)
    }

    func testSpeedTestHistoryStorePersistsAndCapsRecords() {
        let suite = "com.macbreeze.test.speed.\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }

        let r1 = SpeedTestRecord(downloadMbps: 320, uploadMbps: 110, pingMs: 14, jitterMs: 1.5, serverName: "Edge A", grade: .excellent)
        let r2 = SpeedTestRecord(downloadMbps: 480, uploadMbps: 150, pingMs: 11, jitterMs: 1.1, serverName: "Edge B", grade: .excellent)

        _ = SpeedTestHistoryStore.append(r1, maxCount: 2, suiteName: suite)
        let afterSecond = SpeedTestHistoryStore.append(r2, maxCount: 2, suiteName: suite)
        XCTAssertEqual(afterSecond.count, 2)
        XCTAssertEqual(afterSecond.first?.serverName, "Edge B")

        let reloaded = SpeedTestHistoryStore.load(suiteName: suite)
        XCTAssertEqual(reloaded, afterSecond)
    }
}
