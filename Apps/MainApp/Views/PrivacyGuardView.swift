import CoreKit
import PrivacyGuardKit
import SwiftUI

@MainActor
final class PrivacyGuardViewModel: ObservableObject {
    @Published var snapshot: PrivacySnapshot = .idle
    @Published var events: [PrivacyAccessEvent] = []
    @Published var settings: PrivacyGuardSettings = PrivacyGuardSettings.load()
    @Published var latestAlert: PrivacyAlertNotification?

    private let monitor = PrivacyDeviceMonitor(persistToSharedStore: true)
    private var timer: Timer?
    private var eventsObserver: NSObjectProtocol?

    func startMonitoring() {
        settings = PrivacyGuardSettings.load()
        events = monitor.reloadPersistedHistory()
        pollOnce()

        if eventsObserver == nil {
            eventsObserver = DistributedNotificationCenter.default().addObserver(
                forName: PrivacyEventStore.changedNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.events = self.monitor.reloadPersistedHistory()
                }
            }
        }

        timer?.invalidate()
        let newTimer = Timer(timeInterval: 1.5, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.pollOnce()
            }
        }
        newTimer.tolerance = 0.25
        RunLoop.main.add(newTimer, forMode: .common)
        timer = newTimer
    }

    func stopMonitoring() {
        timer?.invalidate()
        timer = nil
        if let obs = eventsObserver {
            DistributedNotificationCenter.default().removeObserver(obs)
            eventsObserver = nil
        }
    }

    func pollOnce() {
        let outcome = monitor.poll(settings: settings)
        snapshot = outcome.snapshot
        events = outcome.events
        if let firstAlert = outcome.newlyTriggeredAlerts.first {
            latestAlert = firstAlert
        }
    }

    func saveSettings() {
        settings.save()
        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name("com.macbreeze.privacySettingsChanged"),
            object: nil,
            userInfo: nil,
            deliverImmediately: true
        )
    }

    func clearHistory() {
        monitor.clearHistory()
        events = monitor.currentEvents()
    }
}

struct PrivacyGuardView: View {
    @ObservedObject var viewModel: PrivacyGuardViewModel
    let onBack: () -> Void

    private static let timeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "HH:mm:ss"
        return df
    }()

    var body: some View {
        VStack(spacing: 0) {
            topHeader
            Divider().opacity(0.6)

            if let alert = viewModel.latestAlert {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.shield.fill")
                        .font(.system(size: 16))
                        .foregroundColor(.red)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(alert.headline)
                            .font(.system(size: 12, weight: .semibold))
                        Text(alert.detailText)
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    Button("前往系统设置") {
                        PrivacyDeviceMonitor.openSystemPrivacySettings(for: alert.kind)
                    }
                    .font(.system(size: 11, weight: .medium))
                    .buttonStyle(AppleSecondaryButtonStyle(horizontalPadding: 11, verticalPadding: 5))

                    Button {
                        viewModel.latestAlert = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10))
                            .foregroundColor(.secondary)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(Color.red.opacity(0.10))
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    // 3 Live Hardware Status Cards
                    HStack(spacing: 12) {
                        deviceStatusCard(
                            state: viewModel.snapshot.camera,
                            isGuardEnabled: Binding(
                                get: { viewModel.settings.cameraGuardEnabled },
                                set: {
                                    viewModel.settings.cameraGuardEnabled = $0
                                    viewModel.saveSettings()
                                }
                            ),
                            tint: .blue
                        )
                        deviceStatusCard(
                            state: viewModel.snapshot.microphone,
                            isGuardEnabled: Binding(
                                get: { viewModel.settings.microphoneGuardEnabled },
                                set: {
                                    viewModel.settings.microphoneGuardEnabled = $0
                                    viewModel.saveSettings()
                                }
                            ),
                            tint: .orange
                        )
                        deviceStatusCard(
                            state: viewModel.snapshot.screenRecording,
                            isGuardEnabled: Binding(
                                get: { viewModel.settings.screenGuardEnabled },
                                set: {
                                    viewModel.settings.screenGuardEnabled = $0
                                    viewModel.saveSettings()
                                }
                            ),
                            tint: .purple
                        )
                    }
                    .fixedSize(horizontal: false, vertical: true)

                    // Menu Bar Integration Info + High-Load Guard Sync Card
                    HStack(spacing: 12) {
                        Image(systemName: "checkmark.shield.fill")
                            .font(.system(size: 18))
                            .foregroundColor(.teal)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("已与顶部菜单栏守护及历史记录双向同步")
                                .font(.system(size: 12.5, weight: .semibold))
                            Text("即使关闭主窗口，菜单栏驻留进程仍会持续监测并记录摄像头、麦克风与录屏调用；再次打开主程序可查看完整历史。")
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                        }
                        Spacer(minLength: 10)
                        Toggle("高负载提醒", isOn: Binding(
                            get: { viewModel.settings.highLoadAlertEnabled },
                            set: {
                                viewModel.settings.highLoadAlertEnabled = $0
                                viewModel.saveSettings()
                            }
                        ))
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .font(.system(size: 11.5, weight: .medium))
                    }
                    .padding(12)
                    .background(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(Color.teal.opacity(0.08))
                            .overlay(
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .strokeBorder(Color.teal.opacity(0.22), lineWidth: 0.8)
                            )
                    )

                    // Live Access Event Timeline
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("实时设备调用记录")
                                .font(.system(size: 13, weight: .semibold))
                            ApplePillBadge(text: "\(viewModel.events.count) 条", tint: .secondary)
                            Spacer()
                            if !viewModel.events.isEmpty {
                                Button("清空历史") {
                                    viewModel.clearHistory()
                                }
                                .font(.system(size: 11, weight: .medium))
                                .buttonStyle(AppleSecondaryButtonStyle(horizontalPadding: 10, verticalPadding: 4.5))
                            }
                        }

                        if viewModel.events.isEmpty {
                            HStack(spacing: 10) {
                                Image(systemName: "shield.lefthalf.filled")
                                    .font(.system(size: 20))
                                    .foregroundColor(.green)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("暂无隐私设备调用记录")
                                        .font(.system(size: 12.5, weight: .medium))
                                    Text("当有应用调用摄像头、麦克风或进行屏幕录制时，这里将实时记录时间与关联应用。")
                                        .font(.system(size: 11))
                                        .foregroundColor(.secondary)
                                }
                                Spacer()
                            }
                            .padding(16)
                            .background(cardSurface)
                        } else {
                            VStack(spacing: 0) {
                                ForEach(viewModel.events) { event in
                                    eventRow(event)
                                    if event.id != viewModel.events.last?.id {
                                        Divider().opacity(0.35).padding(.leading, 40)
                                    }
                                }
                            }
                            .background(cardSurface)
                            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                        }
                    }
                }
                .padding(18)
            }
        }
        .onAppear { viewModel.startMonitoring() }
        .onDisappear { viewModel.stopMonitoring() }
    }

    private var topHeader: some View {
        ModuleHeaderView(
            title: "隐私设备调用守护",
            subtitle: "基于 CoreMediaIO & CoreAudio 底层硬件状态实时监测",
            onBack: {
                viewModel.stopMonitoring()
                onBack()
            }
        ) {
            HStack(spacing: 6) {
                Circle()
                    .fill(viewModel.snapshot.anyActive ? Color.red : Color.green)
                    .frame(width: 7, height: 7)
                Text(viewModel.snapshot.anyActive ? "检测到设备正在调用" : "全部设备安全空闲")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(viewModel.snapshot.anyActive ? .red : .secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                Capsule(style: .continuous)
                    .fill((viewModel.snapshot.anyActive ? Color.red : Color.green).opacity(0.10))
            )
        }
    }

    private func deviceStatusCard(
        state: PrivacyDeviceState,
        isGuardEnabled: Binding<Bool>,
        tint: Color
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill((state.isActive ? Color.red : tint).opacity(0.14))
                        .frame(width: 34, height: 34)
                    Image(systemName: state.kind.iconName)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(state.isActive ? .red : tint)
                }

                Spacer()

                ApplePillBadge(
                    text: state.isActive ? "正在调用" : "空闲",
                    tint: state.isActive ? .red : .green
                )
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(state.kind.title)
                    .font(.system(size: 14, weight: .semibold))
                if state.isActive {
                    Text(state.activeDeviceNames.first ?? "硬件已激活")
                        .font(.system(size: 11))
                        .foregroundColor(.red)
                        .lineLimit(1)
                } else {
                    Text("未检测到占用进程")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }
            }

            if !state.suspectedApps.isEmpty {
                Text("关联：\(state.suspectedApps.joined(separator: "、"))")
                    .font(.system(size: 10.5))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 0)

            Divider().opacity(0.4)

            HStack {
                Toggle("开启提醒", isOn: isGuardEnabled)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .font(.system(size: 11))
                Spacer()
                Button {
                    PrivacyDeviceMonitor.openSystemPrivacySettings(for: state.kind)
                } label: {
                    Text("权限设置")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundColor(.accentColor)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.75))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(
                            state.isActive ? Color.red.opacity(0.45) : Color.primary.opacity(0.08),
                            lineWidth: state.isActive ? 1.2 : 0.8
                        )
                )
        )
    }

    private func eventRow(_ event: PrivacyAccessEvent) -> some View {
        HStack(spacing: 10) {
            Image(systemName: event.kind.iconName)
                .font(.system(size: 13))
                .foregroundColor(event.isOngoing ? .red : .secondary)
                .frame(width: 24)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("\(event.kind.title) · \(event.deviceName)")
                        .font(.system(size: 12.5, weight: .medium))
                    if event.isOngoing {
                        ApplePillBadge(text: "进行中", tint: .red)
                    }
                }
                if !event.suspectedApps.isEmpty {
                    Text("可能关联应用：\(event.suspectedApps.joined(separator: "、"))")
                        .font(.system(size: 10.5))
                        .foregroundColor(.secondary)
                }
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 2) {
                Text(Self.timeFormatter.string(from: event.startedAt))
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .monospacedDigit()
                Text(event.isOngoing ? "活跃中" : String(format: "持续 %.0f 秒", max(1, event.durationSeconds)))
                    .font(.system(size: 10))
                    .monospacedDigit()
                    .foregroundColor(.secondary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }

    private var cardSurface: some View {
        RoundedRectangle(cornerRadius: 11, style: .continuous)
            .fill(Color(nsColor: .controlBackgroundColor).opacity(0.75))
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.8)
            )
    }
}
