import CoreKit
import DesignKit
import MonitorKit
import NetworkSpeedKit
import PrivacyGuardKit
import SwiftUI
import UninstallerKit

private enum PopoverTab: Int, CaseIterable {
    case cleaner = 0
    case system = 1

    var title: String {
        switch self {
        case .cleaner: return String(localized: "智能清理")
        case .system: return String(localized: "系统状态")
        }
    }
}

/// A destructive popover action waiting for the user's confirmation. The popover is transient,
/// so the confirmation is shown inline instead of in a separate alert window.
private enum PopoverPendingAction: Equatable {
    case quickClean(estimatedBytes: UInt64)
    case terminateProcess(ProcessMemoryEntry)
    case cleanLeftovers(TrashedAppAlert)
}

struct PopoverContentView: View {
    @ObservedObject var viewModel: PopoverViewModel
    let onOpenMainApp: (String?) -> Void
    let onQuitAgent: () -> Void

    @State private var selectedTab: PopoverTab = .cleaner
    @State private var hoveredProcessID: String?
    @State private var hoveredFooterButton: String?
    @State private var pendingAction: PopoverPendingAction?

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider().opacity(0.55)

            Group {
                if selectedTab == .cleaner {
                    cleanerTabContent
                } else {
                    systemTabContent
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if let action = pendingAction {
                confirmationCard(action)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 8)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            } else if let msg = viewModel.statusMessage {
                statusToast(msg)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 8)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }

            Divider().opacity(0.55)
            footerBar
        }
        .frame(width: 360, height: 520)
        .animation(.spring(response: 0.28, dampingFraction: 0.85), value: selectedTab)
        .animation(.easeInOut(duration: 0.2), value: viewModel.statusMessage)
        .animation(.easeInOut(duration: 0.2), value: pendingAction)
    }

    // MARK: - Header Segmented Control

    private var headerBar: some View {
        HStack(spacing: 10) {
            Picker("", selection: $selectedTab) {
                ForEach(PopoverTab.allCases, id: \.self) { tab in
                    Text(tab.title).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    // MARK: - Tab 1: Smart Cleaner & Memory

    private var cleanerTabContent: some View {
        VStack(spacing: 12) {
            if let privacyAlert = viewModel.activePrivacyAlert {
                privacyAlertBanner(privacyAlert)
                    .padding(.horizontal, 14)
                    .padding(.top, 10)
            }

            if let highLoadMsg = viewModel.highLoadAlertMessage {
                highLoadBanner(highLoadMsg)
                    .padding(.horizontal, 14)
                    .padding(.top, viewModel.activePrivacyAlert == nil ? 10 : 0)
            }

            if let alert = viewModel.pendingTrashAlerts.first {
                trashLeftoverBanner(alert)
                    .padding(.horizontal, 14)
                    .padding(.top, (viewModel.activePrivacyAlert == nil && viewModel.highLoadAlertMessage == nil) ? 10 : 0)
            }

            // Smart Junk Quick-Clean Card
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color(red: 0.04, green: 0.52, blue: 1.0), Color(red: 0.22, green: 0.68, blue: 1.0)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 44, height: 44)
                        .shadow(color: Color.accentColor.opacity(0.22), radius: 5, x: 0, y: 2)
                    Image(systemName: "sparkles")
                        .font(.app(.title, weight: .semibold))
                        .foregroundColor(.white)
                }

                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(viewModel.isEstimatingJunk ? String(localized: "估算中...") : ByteFormatter.formatBytes(viewModel.estimatedJunkBytes))
                            .font(.app(.title, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .contentTransition(.numericText())
                            .foregroundColor(.primary)
                        if !viewModel.isEstimatingJunk && viewModel.estimatedJunkBytes > 0 {
                            Text("可释放")
                                .font(.app(.caption, weight: .medium))
                                .foregroundColor(.secondary)
                        }
                    }

                    Text(quickCleanSubtitle)
                        .font(.app(.caption))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 6)

                let hasCleanableJunk = viewModel.estimatedJunkBytes > 0
                Button {
                    if hasCleanableJunk {
                        pendingAction = .quickClean(estimatedBytes: viewModel.estimatedJunkBytes)
                    } else {
                        viewModel.refreshJunkEstimate()
                    }
                } label: {
                    Text(
                        viewModel.isCleaning
                            ? String(localized: "清理中...")
                            : (viewModel.isEstimatingJunk ? String(localized: "扫描中...") : (hasCleanableJunk ? String(localized: "一键快清") : String(localized: "重新扫描")))
                    )
                    .font(.app(.body, weight: .semibold))
                    .foregroundColor(hasCleanableJunk || viewModel.isCleaning ? .white : .primary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(
                        Capsule(style: .continuous)
                            .fill(
                                viewModel.isCleaning || viewModel.isEstimatingJunk
                                    ? Color.secondary.opacity(0.38)
                                    : (hasCleanableJunk ? Color.green : Color.primary.opacity(0.08))
                            )
                    )
                }
                .buttonStyle(.plain)
                .disabled(viewModel.isCleaning || viewModel.isEstimatingJunk)
                .help(hasCleanableJunk ? "仅清理安全推荐项，不触碰个人文件" : "重新估算常见缓存目录")
            }
            .padding(12)
            .background(cardSurface)
            .padding(.horizontal, 14)
            .padding(.top, (viewModel.pendingTrashAlerts.isEmpty && viewModel.activePrivacyAlert == nil && viewModel.highLoadAlertMessage == nil) ? 12 : 0)

            // Memory Pressure & Top Processes Card
            VStack(spacing: 10) {
                HStack(spacing: 12) {
                    // Control Center style live Memory ring gauge
                    ZStack {
                        Circle()
                            .stroke(Color.primary.opacity(0.08), lineWidth: 4.5)
                        Circle()
                            .trim(from: 0, to: min(1.0, max(0.03, viewModel.snapshot.memory.usagePercent / 100.0)))
                            .stroke(memoryTint, style: StrokeStyle(lineWidth: 4.5, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .animation(.spring(response: 0.5, dampingFraction: 0.82), value: viewModel.snapshot.memory.usagePercent)

                        Text(String(format: "%.0f%%", viewModel.snapshot.memory.usagePercent))
                            .font(.app(.caption2, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .contentTransition(.numericText())
                            .foregroundColor(.primary)
                    }
                    .frame(width: 40, height: 40)

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text("内存压力")
                                .font(.app(.callout, weight: .semibold))
                                .foregroundColor(.primary)
                            Text(memoryStatusLabel)
                                .font(.app(.caption2, weight: .semibold))
                                .foregroundColor(memoryTint)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(Capsule().fill(memoryTint.opacity(0.14)))
                        }

                        Text(memoryGuidanceText)
                            .font(.app(.caption2))
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 4)

                    Button {
                        viewModel.releaseMemory()
                    } label: {
                        Text(viewModel.isReleasingMemory ? "整理中..." : "释放缓存")
                            .font(.app(.caption, weight: .medium))
                            .foregroundColor(.accentColor)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(Color.accentColor.opacity(0.12))
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(viewModel.isReleasingMemory)
                }

                Divider().opacity(0.45)

                // Top Memory Processes
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 5) {
                        let maxMem = max(1, viewModel.snapshot.topProcesses.first?.memoryBytes ?? 1)
                        ForEach(viewModel.snapshot.topProcesses) { proc in
                            processRow(proc, maxMem: maxMem)
                        }
                    }
                }
            }
            .padding(12)
            .background(cardSurface)
            .padding(.horizontal, 14)
            .padding(.bottom, 10)
        }
    }

    private func highLoadBanner(_ message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "flame.fill")
                .font(.app(.headline, weight: .semibold))
                .foregroundColor(.orange)

            VStack(alignment: .leading, spacing: 2) {
                Text("系统高负载提示")
                    .font(.app(.caption, weight: .semibold))
                    .foregroundColor(.primary)
                Text(message)
                    .font(.app(.caption2))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            Button {
                viewModel.dismissHighLoadAlert()
            } label: {
                Image(systemName: "xmark")
                    .font(.app(.caption2, weight: .semibold))
                    .foregroundColor(.secondary)
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("5 分钟内不再提示")
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color.orange.opacity(0.10))
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(Color.orange.opacity(0.24), lineWidth: 0.8)
                )
        )
    }

    private func privacyAlertBanner(_ alert: PrivacyAlertNotification) -> some View {
        HStack(spacing: 10) {
            Image(systemName: alert.kind.iconName)
                .font(.app(.headline, weight: .semibold))
                .foregroundColor(.red)

            VStack(alignment: .leading, spacing: 2) {
                Text(alert.headline)
                    .font(.app(.caption, weight: .semibold))
                    .foregroundColor(.primary)
                Text(alert.detailText)
                    .font(.app(.caption2))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            Button {
                onOpenMainApp("privacy")
            } label: {
                Text("详情")
                    .font(.app(.caption2, weight: .semibold))
                    .foregroundColor(.red)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Color.red.opacity(0.14)))
            }
            .buttonStyle(.plain)
            .help("在主程序中打开隐私设备守护")

            Button {
                PrivacyDeviceMonitor.openSystemPrivacySettings(for: alert.kind)
            } label: {
                Text("设置")
                    .font(.app(.caption2, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Color.red))
            }
            .buttonStyle(.plain)

            Button {
                viewModel.dismissPrivacyAlert()
            } label: {
                Image(systemName: "xmark")
                    .font(.app(.caption2, weight: .semibold))
                    .foregroundColor(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color.red.opacity(0.10))
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(Color.red.opacity(0.26), lineWidth: 0.8)
                )
        )
    }

    private func trashLeftoverBanner(_ alert: TrashedAppAlert) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "trash.circle.fill")
                .font(.app(.title))
                .foregroundColor(.orange)

            VStack(alignment: .leading, spacing: 2) {
                Text("发现已卸载应用残留")
                    .font(.app(.caption, weight: .semibold))
                    .foregroundColor(.primary)
                Text("\(alert.appName) · \(alert.leftovers.count) 项（\(ByteFormatter.formatBytes(alert.totalLeftoverBytes))）")
                    .font(.app(.caption2))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }
            .contentShape(Rectangle())
            .onTapGesture {
                onOpenMainApp("uninstaller")
            }
            .help("点击在主程序「应用卸载」中查看详情")

            Spacer(minLength: 4)

            Button {
                pendingAction = .cleanLeftovers(alert)
            } label: {
                Text(viewModel.isCleaningLeftovers ? "清理中" : "清理")
                    .font(.app(.caption, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4.5)
                    .background(Capsule().fill(Color.orange))
            }
            .buttonStyle(.plain)
            .disabled(viewModel.isCleaningLeftovers)

            Button {
                viewModel.dismissTrashAlert(alert)
            } label: {
                Image(systemName: "xmark")
                    .font(.app(.caption2, weight: .semibold))
                    .foregroundColor(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color.orange.opacity(0.10))
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(Color.orange.opacity(0.24), lineWidth: 0.8)
                )
        )
    }

    private var quickCleanSubtitle: String {
        if viewModel.isEstimatingJunk {
            return String(localized: "正在快速扫描常见缓存目录")
        } else if viewModel.estimatedJunkBytes >= 100 * 1024 * 1024 {
            return String(localized: "发现较多安全缓存，建议立即释放")
        } else if viewModel.estimatedJunkBytes > 0 {
            return String(localized: "少量缓存，可随时一键清理")
        } else {
            return String(localized: "当前非常清爽，无需清理")
        }
    }

    private var memoryTint: Color {
        let pct = viewModel.snapshot.memory.usagePercent
        if pct >= 85 { return .red }
        if pct >= 68 { return .orange }
        return .green
    }

    private var memoryStatusLabel: String {
        let pct = viewModel.snapshot.memory.usagePercent
        if pct >= 85 { return String(localized: "偏高") }
        if pct >= 68 { return String(localized: "适中") }
        return String(localized: "流畅")
    }

    private var memoryGuidanceText: String {
        let pct = viewModel.snapshot.memory.usagePercent
        if pct >= 85 {
            return String(localized: "建议退出高占用应用或释放缓存")
        } else if pct >= 68 {
            return String(localized: "悬停下方高占用应用可温和退出")
        } else {
            return String(localized: "当前内存充裕，系统运行流畅")
        }
    }

    private func processRow(_ proc: ProcessMemoryEntry, maxMem: UInt64) -> some View {
        let ratio = min(1.0, max(0.06, Double(proc.memoryBytes) / Double(maxMem)))
        let isHovered = hoveredProcessID == proc.id

        return HStack(spacing: 8) {
            ZStack(alignment: .leading) {
                GeometryReader { geo in
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.accentColor.opacity(isHovered ? 0.16 : 0.08))
                        .frame(width: geo.size.width * ratio)
                }

                HStack(spacing: 8) {
                    Image(nsImage: viewModel.icon(for: proc))
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 20, height: 20)

                    Text(proc.name)
                        .font(.app(.body, weight: .medium))
                        .foregroundColor(.primary)
                        .lineLimit(1)

                    Spacer(minLength: 4)
                }
                .padding(.horizontal, 7)
            }
            .frame(height: 28)

            Text(ByteFormatter.formatMemoryBytes(proc.memoryBytes))
                .font(.app(.caption, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundColor(.secondary)
                .frame(width: 62, alignment: .trailing)

            Button {
                pendingAction = .terminateProcess(proc)
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.app(.callout))
                    .foregroundColor(isHovered ? .red.opacity(0.85) : .secondary.opacity(0.35))
            }
            .buttonStyle(.plain)
            .help("温和退出 \(proc.name)")
        }
        .padding(.vertical, 1)
        .contentShape(Rectangle())
        .onHover { hovering in
            hoveredProcessID = hovering ? proc.id : (hoveredProcessID == proc.id ? nil : hoveredProcessID)
        }
    }

    // MARK: - Tab 2: System Metrics & Controls

    private var systemTabContent: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 12) {
                // 3-column Control Center Circular Ring Metric Cards
                HStack(spacing: 8) {
                    ringMetricCard(
                        progress: min(1.0, max(0.02, viewModel.snapshot.cpuPercent / 100.0)),
                        tint: viewModel.snapshot.cpuPercent >= 80 ? .red : .blue,
                        value: String(format: "%.0f%%", viewModel.snapshot.cpuPercent),
                        label: String(localized: "CPU 负载"),
                        sublabel: viewModel.snapshot.sensors.cpuTemperatureCelsius.map { String(format: "%.0f°C", $0) } ?? "--"
                    )
                    ringMetricCard(
                        progress: min(1.0, max(0.02, viewModel.snapshot.memory.usagePercent / 100.0)),
                        tint: memoryTint,
                        value: String(format: "%.0f%%", viewModel.snapshot.memory.usagePercent),
                        label: String(localized: "内存占用"),
                        sublabel: String(localized: "已用 \(ByteFormatter.formatMemoryBytes(viewModel.snapshot.memory.usedBytes))")
                    )
                    ringMetricCard(
                        progress: min(1.0, max(0.02, viewModel.snapshot.disk.usagePercent / 100.0)),
                        tint: viewModel.snapshot.disk.usagePercent >= 85 ? .red : .purple,
                        value: String(format: "%.0f%%", viewModel.snapshot.disk.usagePercent),
                        label: String(localized: "磁盘已用"),
                        sublabel: ByteFormatter.formatBytes(viewModel.snapshot.disk.availableBytes)
                    )
                }
                .padding(.top, 12)

                // Disk Space Visual Bar Card
                VStack(alignment: .leading, spacing: 7) {
                    HStack {
                        Label(ByteFormatter.rootVolumeName, systemImage: "internaldrive")
                            .font(.app(.body, weight: .semibold))
                            .foregroundColor(.primary)
                            .lineLimit(1)
                        Spacer()
                        Text("可用 \(ByteFormatter.formatBytes(viewModel.snapshot.disk.availableBytes))")
                            .font(.app(.caption, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundColor(.accentColor)
                    }

                    GeometryReader { geo in
                        let ratio = min(1.0, max(0.03, viewModel.snapshot.disk.usagePercent / 100.0))
                        ZStack(alignment: .leading) {
                            Capsule(style: .continuous)
                                .fill(Color.primary.opacity(0.08))
                            Capsule(style: .continuous)
                                .fill(viewModel.snapshot.disk.usagePercent >= 85 ? Color.red : Color.accentColor)
                                .frame(width: geo.size.width * ratio)
                        }
                    }
                    .frame(height: 5)

                    HStack(spacing: 10) {
                        Text("总容量 \(ByteFormatter.formatBytes(viewModel.snapshot.disk.totalBytes))")
                            .font(.app(.caption2))
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        diskCardLink("硬件详情", route: "hardware")
                        diskCardLink("空间分析", route: "space_analyze")
                    }
                }
                .padding(12)
                .background(cardSurface)

                // Live Network Activity & Quick Speed Test Card
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        Label("实时网速", systemImage: "network")
                            .font(.app(.body, weight: .semibold))
                            .foregroundColor(.primary)
                        Spacer()
                        Label(ByteFormatter.formatSpeed(viewModel.snapshot.network.uploadBytesPerSec), systemImage: "arrow.up")
                            .font(.app(.caption2, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundColor(.blue)
                        Label(ByteFormatter.formatSpeed(viewModel.snapshot.network.downloadBytesPerSec), systemImage: "arrow.down")
                            .font(.app(.caption2, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundColor(.green)
                    }

                    NetworkSparklineView(
                        upload: viewModel.snapshot.uploadHistory,
                        download: viewModel.snapshot.downloadHistory
                    )
                    .frame(height: 54)

                    HStack(spacing: 8) {
                        if viewModel.speedTestProgress.phase == .completed,
                           let dl = viewModel.speedTestProgress.downloadMbps,
                           let ul = viewModel.speedTestProgress.uploadMbps {
                            Text("↓ \(SpeedTestProgress.formatMbps(dl)) · ↑ \(SpeedTestProgress.formatMbps(ul))")
                                .font(.app(.caption2, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                                .foregroundColor(.primary)
                            if let ping = viewModel.speedTestProgress.pingMs {
                                Text("\(Int(ping.rounded()))ms")
                                    .font(.app(.caption2))
                                    .monospacedDigit()
                                    .foregroundColor(.secondary)
                            }
                        } else if viewModel.speedTestProgress.phase.isRunning {
                            Text(viewModel.speedTestProgress.phase.title)
                                .font(.app(.caption2))
                                .foregroundColor(.secondary)
                            if viewModel.speedTestProgress.currentMbps > 0 {
                                Text(SpeedTestProgress.formatMbps(viewModel.speedTestProgress.currentMbps))
                                    .font(.app(.caption2, weight: .semibold, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundColor(.green)
                            }
                        } else if case .failed = viewModel.speedTestProgress.phase {
                            Text("测速失败，请检查网络连接")
                                .font(.app(.caption2))
                                .foregroundColor(.red)
                        } else {
                            Text("点击右侧快速测试当前宽带上下行速率")
                                .font(.app(.caption2))
                                .foregroundColor(.secondary)
                        }

                        Spacer(minLength: 4)

                        Button {
                            onOpenMainApp("network_speed")
                        } label: {
                            Text("详情")
                                .font(.app(.caption2, weight: .medium))
                                .foregroundColor(.secondary)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3.5)
                                .background(
                                    Capsule(style: .continuous)
                                        .fill(Color.primary.opacity(0.06))
                                )
                        }
                        .buttonStyle(.plain)
                        .help("打开主程序完整网络测速")

                        Button {
                            viewModel.toggleQuickSpeedTest()
                        } label: {
                            Text(viewModel.speedTestProgress.phase.isRunning ? "停止" : "测速")
                                .font(.app(.caption2, weight: .semibold))
                                .foregroundColor(.accentColor)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 3.5)
                                .background(
                                    Capsule(style: .continuous)
                                        .fill(Color.accentColor.opacity(0.12))
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(12)
                .background(cardSurface)

                // Smart Protection Switches (Real CoreMediaIO / CoreAudio Privacy Guard)
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("隐私与提醒守护")
                            .font(.app(.caption, weight: .semibold))
                            .foregroundColor(.secondary)
                        Spacer()
                        Text(viewModel.privacySnapshot.anyActive ? "检测到设备调用" : "实时硬件监测")
                            .font(.app(.caption2, weight: viewModel.privacySnapshot.anyActive ? .semibold : .regular))
                            .foregroundColor(viewModel.privacySnapshot.anyActive ? .red : .secondary.opacity(0.75))
                    }

                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                        privacyToggleCard(
                            icon: "camera.fill",
                            tint: .blue,
                            title: String(localized: "摄像头提醒"),
                            isLiveActive: viewModel.privacySnapshot.camera.isActive,
                            isOn: Binding(
                                get: { viewModel.privacySettings.cameraGuardEnabled },
                                set: {
                                    var updated = viewModel.privacySettings
                                    updated.cameraGuardEnabled = $0
                                    viewModel.updatePrivacySettings(updated)
                                }
                            )
                        )
                        privacyToggleCard(
                            icon: "mic.fill",
                            tint: .orange,
                            title: String(localized: "麦克风提醒"),
                            isLiveActive: viewModel.privacySnapshot.microphone.isActive,
                            isOn: Binding(
                                get: { viewModel.privacySettings.microphoneGuardEnabled },
                                set: {
                                    var updated = viewModel.privacySettings
                                    updated.microphoneGuardEnabled = $0
                                    viewModel.updatePrivacySettings(updated)
                                }
                            )
                        )
                        privacyToggleCard(
                            icon: "rectangle.dashed.badge.record",
                            tint: .purple,
                            title: String(localized: "录屏守护"),
                            isLiveActive: viewModel.privacySnapshot.screenRecording.isActive,
                            isOn: Binding(
                                get: { viewModel.privacySettings.screenGuardEnabled },
                                set: {
                                    var updated = viewModel.privacySettings
                                    updated.screenGuardEnabled = $0
                                    viewModel.updatePrivacySettings(updated)
                                }
                            )
                        )
                        privacyToggleCard(
                            icon: "bell.badge.fill",
                            tint: .green,
                            title: String(localized: "高负载提示"),
                            isLiveActive: false,
                            isOn: Binding(
                                get: { viewModel.privacySettings.highLoadAlertEnabled },
                                set: {
                                    var updated = viewModel.privacySettings
                                    updated.highLoadAlertEnabled = $0
                                    viewModel.updatePrivacySettings(updated)
                                }
                            )
                        )
                    }
                }
                .padding(.bottom, 10)
            }
            .padding(.horizontal, 14)
        }
    }

    private func ringMetricCard(progress: Double, tint: Color, value: String, label: String, sublabel: String) -> some View {
        VStack(spacing: 6) {
            ZStack {
                Circle()
                    .stroke(Color.primary.opacity(0.08), lineWidth: 4.5)
                Circle()
                    .trim(from: 0, to: progress)
                    .stroke(tint, style: StrokeStyle(lineWidth: 4.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.spring(response: 0.5, dampingFraction: 0.82), value: progress)

                Text(value)
                    .font(.app(.body, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .foregroundColor(.primary)
            }
            .frame(width: 44, height: 44)

            VStack(spacing: 1) {
                Text(label)
                    .font(.app(.caption2, weight: .semibold))
                    .foregroundColor(.primary)
                Text(sublabel)
                    .font(.system(size: 9.5))
                    .monospacedDigit()
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(cardSurface)
    }

    private func privacyToggleCard(
        icon: String,
        tint: Color,
        title: String,
        isLiveActive: Bool,
        isOn: Binding<Bool>
    ) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.app(.caption, weight: .semibold))
                    .foregroundColor(isLiveActive ? .red : (isOn.wrappedValue ? tint : .secondary))
                Text(title)
                    .font(.app(.caption, weight: .medium))
                    .foregroundColor(.primary)
                    .lineLimit(1)
                if isLiveActive {
                    Circle()
                        .fill(Color.red)
                        .frame(width: 6, height: 6)
                }
            }

            HStack {
                Text(isLiveActive ? String(localized: "调用中") : (isOn.wrappedValue ? String(localized: "已开启") : String(localized: "未开启")))
                    .font(.app(.caption2, weight: .medium))
                    .foregroundColor(isLiveActive ? .red : (isOn.wrappedValue ? .green : .secondary))
                Spacer()
                // Named after the card for VoiceOver; the title is drawn above.
                Toggle(title, isOn: isOn)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.mini)
            }
        }
        .padding(10)
        .background(cardSurface)
    }

    // MARK: - Status Toast & Footer Bar

    private func confirmationCard(_ action: PopoverPendingAction) -> some View {
        let title: String
        let message: String
        let confirmTitle: String
        let tint: Color
        var detailRoute: String?

        switch action {
        case .quickClean(let bytes):
            title = String(localized: "永久删除约 \(ByteFormatter.formatBytes(bytes)) 的缓存与日志？")
            message = String(localized: "只清理「建议清理」项。文件会被直接删除，不进入废纸篓，无法恢复。")
            confirmTitle = String(localized: "永久删除")
            tint = .red
            detailRoute = "smart_scan"
        case .terminateProcess(let proc):
            title = String(localized: "退出「\(proc.name)」？")
            message = String(localized: "未保存的内容可能丢失，应用可能会先询问是否保存。")
            confirmTitle = String(localized: "退出")
            tint = .orange
        case .cleanLeftovers(let alert):
            title = String(localized: "清理「\(alert.appName)」的 \(alert.leftovers.count) 项残留？")
            message = String(localized: "共 \(ByteFormatter.formatBytes(alert.totalLeftoverBytes))，将移至废纸篓，可以从废纸篓恢复。")
            confirmTitle = String(localized: "移至废纸篓")
            tint = .orange
            detailRoute = "uninstaller"
        }

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 7) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.app(.body))
                    .foregroundColor(tint)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.app(.caption, weight: .semibold))
                        .foregroundColor(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(message)
                        .font(.app(.caption))
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            HStack(spacing: 8) {
                if let route = detailRoute {
                    Button("查看清单") {
                        pendingAction = nil
                        onOpenMainApp(route)
                    }
                    .buttonStyle(.link)
                    .font(.app(.caption, weight: .medium))
                }

                Spacer(minLength: 4)

                Button("取消") {
                    pendingAction = nil
                }
                .keyboardShortcut(.cancelAction)
                .controlSize(.small)

                Button(confirmTitle) {
                    pendingAction = nil
                    perform(action)
                }
                .controlSize(.small)
                .tint(tint)
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(tint.opacity(0.10))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(tint.opacity(0.26), lineWidth: 0.8)
        )
    }

    private func perform(_ action: PopoverPendingAction) {
        switch action {
        case .quickClean:
            viewModel.quickClean()
        case .terminateProcess(let proc):
            viewModel.terminateProcess(proc)
        case .cleanLeftovers(let alert):
            viewModel.cleanTrashAlert(alert)
        }
    }

    private func statusToast(_ message: String) -> some View {
        let tint: Color = viewModel.statusMessageIsWarning ? .orange : .green
        return HStack(spacing: 6) {
            Image(systemName: viewModel.statusMessageIsWarning ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .font(.app(.caption))
                .foregroundColor(tint)
            Text(message)
                .font(.app(.caption, weight: .medium))
                .foregroundColor(.primary)
                .lineLimit(1)
            Spacer(minLength: 4)
            Button {
                viewModel.dismissStatusMessage()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundColor(.secondary)
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭提示")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(tint.opacity(0.12))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(tint.opacity(0.22), lineWidth: 0.7)
        )
    }

    private var footerBar: some View {
        HStack(spacing: 10) {
            Button {
                onQuitAgent()
            } label: {
                Image(systemName: "power")
                    .font(.app(.body, weight: .medium))
                    .foregroundColor(hoveredFooterButton == "quit" ? .red : .secondary)
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(Color.primary.opacity(hoveredFooterButton == "quit" ? 0.11 : 0.06)))
            }
            .buttonStyle(.plain)
            .help("退出菜单栏监控")
            .accessibilityLabel("退出菜单栏监控")
            .onHover { hovering in
                hoveredFooterButton = hovering ? "quit" : (hoveredFooterButton == "quit" ? nil : hoveredFooterButton)
            }

            Spacer()

            Button {
                onOpenMainApp(nil)
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "macwindow")
                        .font(.app(.caption, weight: .semibold))
                    Text("打开 MacBreeze")
                        .font(.app(.body, weight: .semibold))
                }
                .foregroundColor(.white)
                .padding(.horizontal, 16)
                .padding(.vertical, 7)
                .background(
                    Capsule(style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color(red: 0.04, green: 0.52, blue: 1.0), Color(red: 0.22, green: 0.68, blue: 1.0)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                )
                .brightness(hoveredFooterButton == "main" ? 0.06 : 0)
            }
            .buttonStyle(.plain)
            .onHover { hovering in
                hoveredFooterButton = hovering ? "main" : (hoveredFooterButton == "main" ? nil : hoveredFooterButton)
            }

            Spacer()

            Button {
                onOpenMainApp("settings")
            } label: {
                Image(systemName: "gearshape")
                    .font(.app(.body, weight: .medium))
                    .foregroundColor(hoveredFooterButton == "settings" ? .primary : .secondary)
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(Color.primary.opacity(hoveredFooterButton == "settings" ? 0.11 : 0.06)))
            }
            .buttonStyle(.plain)
            .help("设置与权限")
            .accessibilityLabel("设置与权限")
            .onHover { hovering in
                hoveredFooterButton = hovering ? "settings" : (hoveredFooterButton == "settings" ? nil : hoveredFooterButton)
            }

            Button {
                viewModel.refreshJunkEstimate()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.app(.body, weight: .medium))
                    .foregroundColor(hoveredFooterButton == "refresh" ? .primary : .secondary)
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(Color.primary.opacity(hoveredFooterButton == "refresh" ? 0.11 : 0.06)))
            }
            .buttonStyle(.plain)
            .help("刷新可清理空间估算")
            .accessibilityLabel("刷新可清理空间估算")
            .onHover { hovering in
                hoveredFooterButton = hovering ? "refresh" : (hoveredFooterButton == "refresh" ? nil : hoveredFooterButton)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func diskCardLink(_ title: LocalizedStringKey, route: String) -> some View {
        Button {
            onOpenMainApp(route)
        } label: {
            HStack(spacing: 2) {
                Text(title)
                Image(systemName: "chevron.right")
                    .font(.system(size: 8.5, weight: .semibold))
            }
            .font(.app(.caption2, weight: .medium))
            .foregroundColor(.accentColor)
        }
        .buttonStyle(.plain)
    }

    private var cardSurface: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(Color(nsColor: .controlBackgroundColor).opacity(0.75))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.8)
            )
    }
}

private struct NetworkSparklineView: View {
    let upload: [Double]
    let download: [Double]

    var body: some View {
        GeometryReader { geo in
            let midY = geo.size.height / 2
            let maxVal = max(1024.0, (upload + download).max() ?? 1024.0)

            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(0.035))

                Path { path in
                    guard upload.count > 1 else { return }
                    let stepX = geo.size.width / CGFloat(upload.count - 1)
                    path.move(to: CGPoint(x: 0, y: midY))
                    for (idx, val) in upload.enumerated() {
                        let y = midY - CGFloat(val / maxVal) * (midY - 5)
                        path.addLine(to: CGPoint(x: CGFloat(idx) * stepX, y: y))
                    }
                    path.addLine(to: CGPoint(x: geo.size.width, y: midY))
                    path.closeSubpath()
                }
                .fill(
                    LinearGradient(
                        colors: [Color.blue.opacity(0.42), Color.blue.opacity(0.08)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )

                Path { path in
                    guard download.count > 1 else { return }
                    let stepX = geo.size.width / CGFloat(download.count - 1)
                    path.move(to: CGPoint(x: 0, y: midY))
                    for (idx, val) in download.enumerated() {
                        let y = midY + CGFloat(val / maxVal) * (midY - 5)
                        path.addLine(to: CGPoint(x: CGFloat(idx) * stepX, y: y))
                    }
                    path.addLine(to: CGPoint(x: geo.size.width, y: midY))
                    path.closeSubpath()
                }
                .fill(
                    LinearGradient(
                        colors: [Color.green.opacity(0.08), Color.green.opacity(0.42)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )

                Rectangle()
                    .fill(Color.primary.opacity(0.08))
                    .frame(height: 0.8)
                    .position(x: geo.size.width / 2, y: midY)
            }
        }
    }
}
