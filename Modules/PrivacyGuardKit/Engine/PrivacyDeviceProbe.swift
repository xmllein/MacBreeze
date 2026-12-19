import AppKit
import CoreAudio
import CoreMediaIO
import Darwin
import Foundation

public protocol PrivacyHardwareProbing: Sendable {
    func probeSnapshot() -> PrivacySnapshot
}

/// Native zero-subprocess macOS hardware probe for Camera (CoreMediaIO),
/// Microphone (CoreAudio), and Screen Recording (BSD process list).
public final class MacPrivacyHardwareProbe: PrivacyHardwareProbing {
    public init() {}

    public func probeSnapshot() -> PrivacySnapshot {
        let now = Date()
        let activeCameras = queryActiveCameras()
        let activeMics = queryActiveMicrophones()
        let activeScreenProcesses = queryActiveScreenCaptureProcesses()

        let suspectedMediaApps = (activeCameras.isEmpty && activeMics.isEmpty)
            ? []
            : detectLikelyMediaApps()

        let cameraState = PrivacyDeviceState(
            kind: .camera,
            isActive: !activeCameras.isEmpty,
            activeDeviceNames: activeCameras,
            suspectedApps: activeCameras.isEmpty ? [] : suspectedMediaApps,
            sampledAt: now
        )

        let micState = PrivacyDeviceState(
            kind: .microphone,
            isActive: !activeMics.isEmpty,
            activeDeviceNames: activeMics,
            suspectedApps: activeMics.isEmpty ? [] : suspectedMediaApps,
            sampledAt: now
        )

        let screenState = PrivacyDeviceState(
            kind: .screenRecording,
            isActive: !activeScreenProcesses.isEmpty,
            activeDeviceNames: activeScreenProcesses.isEmpty ? [] : [String(localized: "屏幕捕获会话")],
            suspectedApps: activeScreenProcesses,
            sampledAt: now
        )

        return PrivacySnapshot(
            camera: cameraState,
            microphone: micState,
            screenRecording: screenState,
            timestamp: now
        )
    }

    // MARK: - CoreMediaIO Camera Detection

    private func queryActiveCameras() -> [String] {
        var propertyAddress = CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain)
        )

        var dataSize: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(
            CMIOObjectID(kCMIOObjectSystemObject),
            &propertyAddress,
            0,
            nil,
            &dataSize
        ) == noErr, dataSize > 0 else {
            return []
        }

        let count = Int(dataSize) / MemoryLayout<CMIOObjectID>.size
        var deviceIDs = [CMIOObjectID](repeating: 0, count: count)
        var dataUsed: UInt32 = 0

        guard CMIOObjectGetPropertyData(
            CMIOObjectID(kCMIOObjectSystemObject),
            &propertyAddress,
            0,
            nil,
            dataSize,
            &dataUsed,
            &deviceIDs
        ) == noErr else {
            return []
        }

        var activeNames: [String] = []
        for deviceID in deviceIDs {
            var runningAddress = CMIOObjectPropertyAddress(
                mSelector: CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere),
                mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeWildcard),
                mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementWildcard)
            )
            var isRunning: UInt32 = 0
            var runningUsed: UInt32 = 0
            let status = CMIOObjectGetPropertyData(
                deviceID,
                &runningAddress,
                0,
                nil,
                UInt32(MemoryLayout<UInt32>.size),
                &runningUsed,
                &isRunning
            )
            if status == noErr, isRunning != 0 {
                let name = queryCMIODeviceName(deviceID) ?? String(localized: "摄像头设备")
                activeNames.append(name)
            }
        }
        return activeNames
    }

    private func queryCMIODeviceName(_ deviceID: CMIOObjectID) -> String? {
        var nameAddress = CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(kCMIOObjectPropertyName),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain)
        )
        var cfName: Unmanaged<CFString>?
        var dataUsed: UInt32 = 0
        let status = CMIOObjectGetPropertyData(
            deviceID,
            &nameAddress,
            0,
            nil,
            UInt32(MemoryLayout<Unmanaged<CFString>?>.size),
            &dataUsed,
            &cfName
        )
        guard status == noErr, let unwrapped = cfName else { return nil }
        return unwrapped.takeRetainedValue() as String
    }

    // MARK: - CoreAudio Microphone Detection

    private func queryActiveMicrophones() -> [String] {
        var devicesAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        var dataSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(
            AudioObjectID(kAudioObjectSystemObject),
            &devicesAddress,
            0,
            nil,
            &dataSize
        ) == noErr, dataSize > 0 else {
            return []
        }

        let count = Int(dataSize) / MemoryLayout<AudioDeviceID>.size
        var deviceIDs = [AudioDeviceID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &devicesAddress,
            0,
            nil,
            &dataSize,
            &deviceIDs
        ) == noErr else {
            return []
        }

        var activeMics: [String] = []
        for deviceID in deviceIDs {
            // Confirm device has at least 1 input stream
            var streamsAddress = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyStreams,
                mScope: kAudioDevicePropertyScopeInput,
                mElement: kAudioObjectPropertyElementMain
            )
            var streamSize: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(deviceID, &streamsAddress, 0, nil, &streamSize) == noErr,
                  streamSize > 0
            else {
                continue
            }

            // Check if input device is running somewhere
            var runningAddress = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
                mScope: kAudioDevicePropertyScopeInput,
                mElement: kAudioObjectPropertyElementMain
            )
            var isRunning: UInt32 = 0
            var runningSize = UInt32(MemoryLayout<UInt32>.size)
            let status = AudioObjectGetPropertyData(
                deviceID,
                &runningAddress,
                0,
                nil,
                &runningSize,
                &isRunning
            )
            if status == noErr, isRunning != 0 {
                let name = queryAudioDeviceName(deviceID) ?? String(localized: "麦克风设备")
                activeMics.append(name)
            }
        }
        return activeMics
    }

    private func queryAudioDeviceName(_ deviceID: AudioDeviceID) -> String? {
        var nameAddress = AudioObjectPropertyAddress(
            mSelector: kAudioObjectPropertyName,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var cfName: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = AudioObjectGetPropertyData(deviceID, &nameAddress, 0, nil, &size, &cfName)
        guard status == noErr, let unwrapped = cfName else { return nil }
        return unwrapped.takeRetainedValue() as String
    }

    // MARK: - Screen Capture Process Detection

    private static let knownScreenCaptureProcessNames: Set<String> = [
        "screencapture",
        "ScreenSharingAgent",
        "ScreenSharingServer",
        "obs",
        "OBS",
        "Loom",
        "CleanShot X",
        "Kap",
    ]

    private func queryActiveScreenCaptureProcesses() -> [String] {
        let countBytes = proc_listallpids(nil, 0)
        guard countBytes > 0 else { return [] }
        let estimatedCount = Int(countBytes) / MemoryLayout<pid_t>.size + 64
        var pids = [pid_t](repeating: 0, count: estimatedCount)
        let actualBytes = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        guard actualBytes > 0 else { return [] }

        let pidCount = Int(actualBytes) / MemoryLayout<pid_t>.size
        var matched: [String] = []
        var nameBuf = [CChar](repeating: 0, count: Int(MAXPATHLEN))

        for i in 0..<pidCount {
            let pid = pids[i]
            guard pid > 0 else { continue }
            let len = proc_name(pid, &nameBuf, UInt32(nameBuf.count))
            guard len > 0 else { continue }
            let name = String(decoding: nameBuf.prefix(Int(len)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
            if Self.knownScreenCaptureProcessNames.contains(name) {
                matched.append(name)
            }
        }
        return Array(Set(matched)).sorted()
    }

    // MARK: - Candidate Media Apps (Hint)

    private static let mediaCapableBundlePrefixes: [String] = [
        "us.zoom.xos",
        "com.tencent.meeting",
        "com.tencent.xinWeChat",
        "com.electron.lark",
        "com.bytedance.feishu",
        "com.alibaba.DingTalkMac",
        "com.apple.FaceTime",
        "com.apple.PhotoBooth",
        "com.microsoft.teams",
        "com.hnc.Discord",
        "com.tinyspeck.slackmacgap",
        "com.google.Chrome",
        "com.apple.Safari",
        "company.thebrowser.Browser",
        "com.obsproject.obs-studio",
    ]

    private func detectLikelyMediaApps() -> [String] {
        let running = NSWorkspace.shared.runningApplications
        var names: [String] = []
        for app in running where !app.isTerminated {
            guard let bundleID = app.bundleIdentifier else { continue }
            if Self.mediaCapableBundlePrefixes.contains(where: { bundleID.hasPrefix($0) }) {
                if let name = app.localizedName, !name.isEmpty {
                    names.append(name)
                }
            }
        }
        return Array(Set(names)).sorted().prefix(4).map { $0 }
    }
}
