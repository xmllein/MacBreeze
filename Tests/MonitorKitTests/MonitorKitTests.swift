import MonitorKit
import XCTest

final class MonitorKitTests: XCTestCase {
    func testSystemMetricsSamplerLightAndDetailed() {
        let sampler = SystemMetricsSampler()
        let light = sampler.sample(includeDetailed: false)
        XCTAssertGreaterThan(light.memory.totalBytes, 0)
        XCTAssertTrue(light.topProcesses.isEmpty)

        let detailed = sampler.sample(includeDetailed: true)
        XCTAssertGreaterThan(detailed.disk.totalBytes, 0)
        XCTAssertFalse(detailed.topProcesses.isEmpty)
    }

    func testMonitorModuleConfigDisablesReaders() {
        var config = MonitorModuleConfig.default
        config.enableCPU = false
        config.enableProcesses = false

        let sampler = SystemMetricsSampler(config: config)
        let snap = sampler.sample(includeDetailed: true)
        XCTAssertEqual(snap.cpuPercent, 0)
        XCTAssertTrue(snap.topProcesses.isEmpty)
    }

    func testSampleDetailedOnlyPreservesBaseCPUAndNetwork() {
        let sampler = SystemMetricsSampler()
        let base = sampler.sample(includeDetailed: false)
        let updated = sampler.sampleDetailedOnly(base: base)

        XCTAssertEqual(updated.cpuPercent, base.cpuPercent)
        XCTAssertEqual(updated.memory, base.memory)
        XCTAssertEqual(updated.network, base.network)
        XCTAssertGreaterThan(updated.disk.totalBytes, 1)
    }
}
