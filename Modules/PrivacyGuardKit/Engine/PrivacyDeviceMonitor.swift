import AppKit
import Foundation

public struct PrivacyAlertNotification: Sendable, Equatable {
    public let kind: PrivacyDeviceKind
    public let deviceName: String
    public let suspectedApps: [String]
    public let timestamp: Date

    public init(
        kind: PrivacyDeviceKind,
        deviceName: String,
        suspectedApps: [String],
        timestamp: Date = Date()
    ) {
        self.kind = kind
        self.deviceName = deviceName
        self.suspectedApps = suspectedApps
        self.timestamp = timestamp
    }

    public var headline: String {
        String(localized: "\(kind.title)正在被调用")
    }

    public var detailText: String {
        if suspectedApps.isEmpty {
            return String(localized: "检测到设备「\(deviceName)」已开启")
        }
        return String(localized: "设备「\(deviceName)」已开启 · 可能关联：\(suspectedApps.joined(separator: String(localized: "、")))")
    }
}

/// Tracks privacy device activation transitions, maintains recent access history,
/// and emits alerts when guarded devices become active.
public final class PrivacyDeviceMonitor: @unchecked Sendable {
    private let probe: any PrivacyHardwareProbing
    private let lock = NSLock()
    private var lastSnapshot: PrivacySnapshot = .idle
    private var history: [PrivacyAccessEvent] = []
    private var ongoingEventIDs: [PrivacyDeviceKind: UUID] = [:]
    private let maxHistoryCount: Int
    private let persistToSharedStore: Bool
    private let storeSuiteName: String?

    public init(
        probe: any PrivacyHardwareProbing = MacPrivacyHardwareProbe(),
        maxHistoryCount: Int = 50,
        persistToSharedStore: Bool = false,
        storeSuiteName: String? = nil
    ) {
        self.probe = probe
        self.maxHistoryCount = maxHistoryCount
        self.persistToSharedStore = persistToSharedStore
        self.storeSuiteName = storeSuiteName
        if persistToSharedStore {
            self.history = PrivacyEventStore.load(suiteName: storeSuiteName)
        }
    }

    public struct PollOutcome: Sendable {
        public let snapshot: PrivacySnapshot
        public let newlyTriggeredAlerts: [PrivacyAlertNotification]
        public let events: [PrivacyAccessEvent]
    }

    public func poll(settings: PrivacyGuardSettings) -> PollOutcome {
        let current = probe.probeSnapshot()
        return lock.withLock {
            var alerts: [PrivacyAlertNotification] = []
            var historyMutated = false

            for kind in PrivacyDeviceKind.allCases {
                let prevState = lastSnapshot.state(for: kind)
                let newState = current.state(for: kind)

                if !prevState.isActive && newState.isActive {
                    // Transition: Idle -> Active
                    let deviceName = newState.activeDeviceNames.first ?? kind.title
                    let event = PrivacyAccessEvent(
                        kind: kind,
                        deviceName: deviceName,
                        suspectedApps: newState.suspectedApps,
                        startedAt: current.timestamp,
                        endedAt: nil
                    )
                    ongoingEventIDs[kind] = event.id
                    history.insert(event, at: 0)
                    if history.count > maxHistoryCount {
                        history.removeLast(history.count - maxHistoryCount)
                    }
                    historyMutated = true

                    if settings.isEnabled(for: kind) {
                        alerts.append(
                            PrivacyAlertNotification(
                                kind: kind,
                                deviceName: deviceName,
                                suspectedApps: newState.suspectedApps,
                                timestamp: current.timestamp
                            )
                        )
                    }
                } else if prevState.isActive && !newState.isActive {
                    // Transition: Active -> Idle
                    if let activeID = ongoingEventIDs.removeValue(forKey: kind),
                       let idx = history.firstIndex(where: { $0.id == activeID }) {
                        history[idx].endedAt = current.timestamp
                        historyMutated = true
                    }
                }
            }

            if historyMutated && persistToSharedStore {
                PrivacyEventStore.save(history, maxCount: maxHistoryCount, suiteName: storeSuiteName)
            }

            lastSnapshot = current
            return PollOutcome(
                snapshot: current,
                newlyTriggeredAlerts: alerts,
                events: history
            )
        }
    }

    /// Merges newly persisted events (e.g. captured by MenuBarAgent in the background) into local history.
    public func reloadPersistedHistory() -> [PrivacyAccessEvent] {
        guard persistToSharedStore else { return currentEvents() }
        let persisted = PrivacyEventStore.load(suiteName: storeSuiteName)
        return lock.withLock {
            var byID: [UUID: PrivacyAccessEvent] = [:]
            for event in persisted {
                byID[event.id] = event
            }
            // Prefer local ongoing event state for IDs actively tracked in this monitor
            for event in history where ongoingEventIDs.values.contains(event.id) {
                byID[event.id] = event
            }
            history = Array(byID.values.sorted { $0.startedAt > $1.startedAt }.prefix(maxHistoryCount))
            return history
        }
    }

    public func currentEvents() -> [PrivacyAccessEvent] {
        lock.withLock { history }
    }

    public func clearHistory() {
        lock.withLock {
            history.removeAll(where: { !$0.isOngoing })
            if persistToSharedStore {
                PrivacyEventStore.save(history, maxCount: maxHistoryCount, suiteName: storeSuiteName)
            }
        }
    }

    @MainActor
    public static func openSystemPrivacySettings(for kind: PrivacyDeviceKind) {
        guard let url = URL(string: kind.systemSettingsURLString) else { return }
        NSWorkspace.shared.open(url)
    }
}
