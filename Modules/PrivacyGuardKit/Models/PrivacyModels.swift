import Foundation

public enum PrivacyDeviceKind: String, CaseIterable, Identifiable, Sendable, Codable {
    case camera
    case microphone
    case screenRecording

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .camera: return String(localized: "摄像头")
        case .microphone: return String(localized: "麦克风")
        case .screenRecording: return String(localized: "屏幕录制")
        }
    }

    public var iconName: String {
        switch self {
        case .camera: return "camera.fill"
        case .microphone: return "mic.fill"
        case .screenRecording: return "rectangle.dashed.badge.record"
        }
    }

    public var systemSettingsURLString: String {
        switch self {
        case .camera:
            return "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera"
        case .microphone:
            return "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"
        case .screenRecording:
            return "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
        }
    }
}

public struct PrivacyDeviceState: Sendable, Equatable {
    public let kind: PrivacyDeviceKind
    public let isActive: Bool
    public let activeDeviceNames: [String]
    public let suspectedApps: [String]
    public let sampledAt: Date

    public init(
        kind: PrivacyDeviceKind,
        isActive: Bool,
        activeDeviceNames: [String] = [],
        suspectedApps: [String] = [],
        sampledAt: Date = Date()
    ) {
        self.kind = kind
        self.isActive = isActive
        self.activeDeviceNames = activeDeviceNames
        self.suspectedApps = suspectedApps
        self.sampledAt = sampledAt
    }

    public static func idle(_ kind: PrivacyDeviceKind) -> PrivacyDeviceState {
        PrivacyDeviceState(kind: kind, isActive: false)
    }
}

public struct PrivacySnapshot: Sendable, Equatable {
    public let camera: PrivacyDeviceState
    public let microphone: PrivacyDeviceState
    public let screenRecording: PrivacyDeviceState
    public let timestamp: Date

    public init(
        camera: PrivacyDeviceState,
        microphone: PrivacyDeviceState,
        screenRecording: PrivacyDeviceState,
        timestamp: Date = Date()
    ) {
        self.camera = camera
        self.microphone = microphone
        self.screenRecording = screenRecording
        self.timestamp = timestamp
    }

    public static let idle = PrivacySnapshot(
        camera: .idle(.camera),
        microphone: .idle(.microphone),
        screenRecording: .idle(.screenRecording)
    )

    public var allStates: [PrivacyDeviceState] {
        [camera, microphone, screenRecording]
    }

    public var activeDevices: [PrivacyDeviceState] {
        allStates.filter(\.isActive)
    }

    public var anyActive: Bool {
        camera.isActive || microphone.isActive || screenRecording.isActive
    }

    public func state(for kind: PrivacyDeviceKind) -> PrivacyDeviceState {
        switch kind {
        case .camera: return camera
        case .microphone: return microphone
        case .screenRecording: return screenRecording
        }
    }
}

public struct PrivacyAccessEvent: Identifiable, Sendable, Equatable, Codable {
    public let id: UUID
    public let kind: PrivacyDeviceKind
    public let deviceName: String
    public let suspectedApps: [String]
    public let startedAt: Date
    public var endedAt: Date?

    public init(
        id: UUID = UUID(),
        kind: PrivacyDeviceKind,
        deviceName: String,
        suspectedApps: [String],
        startedAt: Date = Date(),
        endedAt: Date? = nil
    ) {
        self.id = id
        self.kind = kind
        self.deviceName = deviceName
        self.suspectedApps = suspectedApps
        self.startedAt = startedAt
        self.endedAt = endedAt
    }

    public var isOngoing: Bool {
        endedAt == nil
    }

    public var durationSeconds: TimeInterval {
        (endedAt ?? Date()).timeIntervalSince(startedAt)
    }
}

public struct PrivacyGuardSettings: Sendable, Equatable, Codable {
    public var cameraGuardEnabled: Bool
    public var microphoneGuardEnabled: Bool
    public var screenGuardEnabled: Bool
    public var highLoadAlertEnabled: Bool

    public init(
        cameraGuardEnabled: Bool = true,
        microphoneGuardEnabled: Bool = true,
        screenGuardEnabled: Bool = true,
        highLoadAlertEnabled: Bool = false
    ) {
        self.cameraGuardEnabled = cameraGuardEnabled
        self.microphoneGuardEnabled = microphoneGuardEnabled
        self.screenGuardEnabled = screenGuardEnabled
        self.highLoadAlertEnabled = highLoadAlertEnabled
    }

    private enum CodingKeys: String, CodingKey {
        case cameraGuardEnabled, microphoneGuardEnabled, screenGuardEnabled, highLoadAlertEnabled
    }

    /// A key missing from the stored JSON (saved by a version that did not have that switch
    /// yet) takes its default, so adding a switch never resets the ones the user already set.
    public init(from decoder: Decoder) throws {
        let defaults = PrivacyGuardSettings()
        let container = try decoder.container(keyedBy: CodingKeys.self)
        cameraGuardEnabled = try container.decodeIfPresent(Bool.self, forKey: .cameraGuardEnabled) ?? defaults.cameraGuardEnabled
        microphoneGuardEnabled = try container.decodeIfPresent(Bool.self, forKey: .microphoneGuardEnabled) ?? defaults.microphoneGuardEnabled
        screenGuardEnabled = try container.decodeIfPresent(Bool.self, forKey: .screenGuardEnabled) ?? defaults.screenGuardEnabled
        highLoadAlertEnabled = try container.decodeIfPresent(Bool.self, forKey: .highLoadAlertEnabled) ?? defaults.highLoadAlertEnabled
    }

    public func isEnabled(for kind: PrivacyDeviceKind) -> Bool {
        switch kind {
        case .camera: return cameraGuardEnabled
        case .microphone: return microphoneGuardEnabled
        case .screenRecording: return screenGuardEnabled
        }
    }

    /// Posted (distributed, across MainApp and MenuBarAgent) after the switches are saved, so a
    /// page that is open in the other process reloads them instead of saving its stale copy
    /// over the change.
    public static let changedNotification = Notification.Name("com.macbreeze.privacySettingsChanged")
    private static let defaultSuiteName = "com.macbreeze.privacy"
    private static let storageKey = "privacy_guard_settings_v1"

    public static func load(suiteName: String? = nil) -> PrivacyGuardSettings {
        let defaults = UserDefaults(suiteName: suiteName ?? defaultSuiteName) ?? .standard
        guard let data = defaults.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode(PrivacyGuardSettings.self, from: data)
        else {
            return PrivacyGuardSettings()
        }
        return decoded
    }

    public func save(suiteName: String? = nil, broadcast: Bool = true) {
        let defaults = UserDefaults(suiteName: suiteName ?? Self.defaultSuiteName) ?? .standard
        if let data = try? JSONEncoder().encode(self) {
            defaults.set(data, forKey: Self.storageKey)
        }
        if broadcast {
            DistributedNotificationCenter.default().postNotificationName(
                Self.changedNotification,
                object: nil,
                userInfo: nil,
                deliverImmediately: true
            )
        }
    }
}

/// Cross-process shared event log so MenuBarAgent background captures are immediately visible
/// when the user opens MainApp's Privacy Guard screen.
public enum PrivacyEventStore {
    public static let changedNotification = Notification.Name("com.macbreeze.privacyEventsChanged")
    private static let defaultSuiteName = "com.macbreeze.privacy"
    private static let storageKey = "privacy_access_events_v1"

    public static func load(suiteName: String? = nil) -> [PrivacyAccessEvent] {
        let defaults = UserDefaults(suiteName: suiteName ?? defaultSuiteName) ?? .standard
        guard let data = defaults.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode([PrivacyAccessEvent].self, from: data)
        else {
            return []
        }
        return decoded
    }

    public static func save(_ events: [PrivacyAccessEvent], maxCount: Int = 50, suiteName: String? = nil, broadcast: Bool = true) {
        let trimmed = Array(events.prefix(maxCount))
        let defaults = UserDefaults(suiteName: suiteName ?? defaultSuiteName) ?? .standard
        if let data = try? JSONEncoder().encode(trimmed) {
            defaults.set(data, forKey: storageKey)
        }
        if broadcast {
            DistributedNotificationCenter.default().postNotificationName(
                changedNotification,
                object: nil,
                userInfo: nil,
                deliverImmediately: true
            )
        }
    }

    public static func clear(suiteName: String? = nil, broadcast: Bool = true) {
        save([], suiteName: suiteName, broadcast: broadcast)
    }
}
