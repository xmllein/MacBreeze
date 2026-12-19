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

final class HardwareProfileReaderTests: XCTestCase {
    func testFamilyNameFromModelIdentifier() {
        XCTAssertEqual(HardwareProfileReader.familyName(forModelIdentifier: "MacBookPro16,1"), "MacBook Pro")
        XCTAssertEqual(HardwareProfileReader.familyName(forModelIdentifier: "MacBookAir10,1"), "MacBook Air")
        XCTAssertEqual(HardwareProfileReader.familyName(forModelIdentifier: "MacBook10,1"), "MacBook")
        XCTAssertEqual(HardwareProfileReader.familyName(forModelIdentifier: "Macmini9,1"), "Mac mini")
        XCTAssertEqual(HardwareProfileReader.familyName(forModelIdentifier: "iMacPro1,1"), "iMac Pro")
        XCTAssertEqual(HardwareProfileReader.familyName(forModelIdentifier: "iMac21,1"), "iMac")
        XCTAssertEqual(HardwareProfileReader.familyName(forModelIdentifier: "Mac14,2"), "Mac")
    }

    func testSystemVersionText() {
        XCTAssertEqual(
            HardwareProfileReader.systemVersionText(OperatingSystemVersion(majorVersion: 15, minorVersion: 2, patchVersion: 0)),
            "macOS Sequoia 15.2"
        )
        XCTAssertEqual(
            HardwareProfileReader.systemVersionText(OperatingSystemVersion(majorVersion: 27, minorVersion: 2, patchVersion: 1)),
            "macOS 27.2.1"
        )
    }

    func testBatteryHealthPercent() {
        XCTAssertEqual(HardwareProfileReader.batteryHealthPercent(fullChargeCapacity: 4600, designCapacity: 5000), 92)
        XCTAssertNil(HardwareProfileReader.batteryHealthPercent(fullChargeCapacity: nil, designCapacity: 5000))
        XCTAssertNil(HardwareProfileReader.batteryHealthPercent(fullChargeCapacity: 4600, designCapacity: 0))
    }

    @MainActor
    func testReadProducesAProfile() {
        let profile = HardwareProfileReader.read()
        XCTAssertFalse(profile.modelName.isEmpty)
        XCTAssertGreaterThan(profile.memoryBytes, 0)
        XCTAssertGreaterThan(profile.processor.totalCores, 0)
        XCTAssertGreaterThan(profile.disk.totalBytes, 0)
    }
}
