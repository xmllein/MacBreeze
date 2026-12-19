import AppKit
import CoreKit
import DesignKit
import MonitorKit
import PrivacyGuardKit
import SwiftUI

struct SettingsView: View {
    @ObservedObject var mainViewModel: MainViewModel

    @State private var menuBarSettings: MenuBarDisplaySettings = MenuBarDisplaySettings.load()
    @State private var privacySettings: PrivacyGuardSettings = PrivacyGuardSettings.load()
    @State private var hasFullDiskAccess: Bool = SystemPermissionChecker.hasFullDiskAccess()
    @State private var statusBanner: String?
    @State private var isConfirmingHelperRemoval = false
    @StateObject private var helperManager = PrivilegedHelperManager()
    @StateObject private var previewSampler = MenuBarPreviewSampler()

    var body: some View {
        VStack(spacing: 0) {
            ModuleHeaderView(
                title: String(localized: "设置与权限"),
                subtitle: String(localized: "菜单栏显示内容、系统权限和特权助手")
            ) {
                Button {
                    refreshSystemStates()
                    statusBanner = String(localized: "已刷新系统权限与状态栏运行状态")
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.clockwise")
                            .font(.app(.caption, weight: .semibold))
                        Text("重新检测")
                            .font(.app(.caption, weight: .medium))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                }
                .buttonStyle(AppleSecondaryButtonStyle())
            }

            Divider().opacity(0.6)

            if let msg = statusBanner {
                InlineStatusBanner(
                    message: msg,
                    kind: .success,
                    autoDismissSeconds: 3.5,
                    onDismiss: { statusBanner = nil }
                )
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    menuBarCustomizationCard
                    permissionsCenterCard
                    guardAlertsCard
                    aboutArchitectureCard
                }
                .padding(18)
            }
        }
        .onAppear {
            refreshSystemStates()
            previewSampler.start()
        }
        .onDisappear {
            previewSampler.stop()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            // The user comes back from System Settings after granting Full Disk Access or
            // approving the helper under Login Items, or after starting the menu bar monitor.
            refreshSystemStates()
        }
        .onReceive(DistributedNotificationCenter.default().publisher(for: PrivacyGuardSettings.changedNotification)) { _ in
            // The reminder switches can be flipped in the menu bar while this page is open.
            privacySettings = PrivacyGuardSettings.load()
        }
        .confirmationDialog(
            "卸载特权助手？",
            isPresented: $isConfirmingHelperRemoval,
            titleVisibility: .visible
        ) {
            Button("卸载助手", role: .destructive) { helperManager.unregister() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("卸载后，系统缓存、诊断日志和 /Library 下的应用残留将不能清理，也不能深度释放内存。之后可以随时在这里重新安装。")
        }
    }

    // MARK: - 1. Menu Bar Customization & Live Preview

    private var menuBarCustomizationCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                AppleSquircleIcon(
                    systemName: "menubar.rectangle",
                    gradient: ApplePalette.primaryGradient,
                    size: 30,
                    iconSize: 14
                )
                VStack(alignment: .leading, spacing: 1) {
                    Text("顶部菜单栏显示定制")
                        .font(.app(.callout, weight: .semibold))
                    Text("关闭不需要的指标可显著节省刘海屏 MacBook 菜单栏空间，修改立即实时生效")
                        .font(.app(.caption))
                        .foregroundColor(.secondary)
                }
                Spacer()
                ApplePillBadge(
                    text: String(localized: "约占 \(Int(menuBarSettings.estimatedStatusItemWidth)) pt"),
                    tint: menuBarSettings.estimatedStatusItemWidth <= 96 ? .green : .blue
                )
            }

            // Live Menu Bar Preview Strip
            HStack {
                Text("菜单栏预览 · 本机实时读数")
                    .font(.app(.caption, weight: .medium))
                    .foregroundColor(.secondary)
                Spacer()
                menuBarPreviewPill
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Color.primary.opacity(0.04))
            )

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 10) {
                settingToggleRow(
                    title: String(localized: "显示 CPU 负载"),
                    subtitle: String(localized: "实时处理器占用百分比"),
                    isOn: Binding(
                        get: { menuBarSettings.showCPU },
                        set: { menuBarSettings.showCPU = $0; saveMenuBarSettings() }
                    )
                )
                settingToggleRow(
                    title: String(localized: "显示内存占用"),
                    subtitle: String(localized: "压力过高自动标橙提醒"),
                    isOn: Binding(
                        get: { menuBarSettings.showMemory },
                        set: { menuBarSettings.showMemory = $0; saveMenuBarSettings() }
                    )
                )
                settingToggleRow(
                    title: String(localized: "显示实时网速"),
                    subtitle: String(localized: "上传与下载上下双行速率"),
                    isOn: Binding(
                        get: { menuBarSettings.showNetworkSpeed },
                        set: { menuBarSettings.showNetworkSpeed = $0; saveMenuBarSettings() }
                    )
                )
                settingToggleRow(
                    title: String(localized: "刘海屏紧凑模式"),
                    subtitle: String(localized: "隐藏文字标签，缩小列宽"),
                    isOn: Binding(
                        get: { menuBarSettings.compactMode },
                        set: { menuBarSettings.compactMode = $0; saveMenuBarSettings() }
                    )
                )
                settingToggleRow(
                    title: String(localized: "隐私调用红点指示"),
                    subtitle: String(localized: "摄像头/麦克风被调用时右上角亮红点"),
                    isOn: Binding(
                        get: { menuBarSettings.showPrivacyIndicator },
                        set: { menuBarSettings.showPrivacyIndicator = $0; saveMenuBarSettings() }
                    )
                )
            }

            Divider().opacity(0.45)

            HStack {
                HStack(spacing: 6) {
                    Circle()
                        .fill(mainViewModel.isMenuBarAgentRunning ? Color.green : Color.secondary.opacity(0.5))
                        .frame(width: 7, height: 7)
                    Text(mainViewModel.isMenuBarAgentRunning ? "菜单栏监控进程正在后台低内存运行" : "菜单栏监控进程当前未运行")
                        .font(.app(.caption))
                        .foregroundColor(.secondary)
                }
                Spacer()
                if !mainViewModel.isMenuBarAgentRunning {
                    Button {
                        mainViewModel.launchMenuBarAgent()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "play.fill").font(.app(.caption2))
                            Text("立即启动菜单栏监控").font(.app(.caption, weight: .semibold))
                        }
                    }
                    .buttonStyle(ApplePrimaryButtonStyle(gradient: ApplePalette.mintGradient, horizontalPadding: 12, verticalPadding: 5))
                }
            }
        }
        .padding(14)
        .background(cardSurface)
    }

    private var menuBarPreviewPill: some View {
        let anyMetric = menuBarSettings.showCPU || menuBarSettings.showMemory || menuBarSettings.showNetworkSpeed
        return ZStack(alignment: .topTrailing) {
            HStack(spacing: menuBarSettings.compactMode ? 5 : 7) {
                if !anyMetric {
                    Image(systemName: "sparkles")
                        .font(.app(.body, weight: .semibold))
                        .foregroundColor(.primary)
                } else {
                    if menuBarSettings.showCPU {
                        VStack(spacing: 0) {
                            Text(previewSampler.cpuText)
                                .font(.system(size: menuBarSettings.valuePointSize, weight: .medium))
                                .monospacedDigit()
                            if !menuBarSettings.compactMode {
                                Text("CPU")
                                    .font(.system(size: MenuBarDisplaySettings.captionPointSize))
                                    .foregroundColor(.secondary)
                            }
                        }
                    }
                    if menuBarSettings.showCPU && (menuBarSettings.showMemory || menuBarSettings.showNetworkSpeed) {
                        Rectangle().fill(Color.primary.opacity(0.18)).frame(width: 1, height: 13)
                    }
                    if menuBarSettings.showMemory {
                        VStack(spacing: 0) {
                            Text(previewSampler.memoryText)
                                .font(.system(size: menuBarSettings.valuePointSize, weight: .medium))
                                .monospacedDigit()
                            if !menuBarSettings.compactMode {
                                Text("MEM")
                                    .font(.system(size: MenuBarDisplaySettings.captionPointSize))
                                    .foregroundColor(.secondary)
                            }
                        }
                    }
                    if menuBarSettings.showMemory && menuBarSettings.showNetworkSpeed {
                        Rectangle().fill(Color.primary.opacity(0.18)).frame(width: 1, height: 13)
                    }
                    if menuBarSettings.showNetworkSpeed {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(previewSampler.uploadText)
                            Text(previewSampler.downloadText)
                        }
                        .font(.system(size: menuBarSettings.speedPointSize))
                        .monospacedDigit()
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.75)
                    )
            )

            if menuBarSettings.showPrivacyIndicator {
                Circle()
                    .fill(Color.red)
                    .frame(width: 5.5, height: 5.5)
                    .offset(x: -3, y: 3)
            }
        }
    }

    // MARK: - 2. Permissions & Access Center

    private var permissionsCenterCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                AppleSquircleIcon(
                    systemName: "lock.shield.fill",
                    gradient: ApplePalette.gradient(for: "privacy"),
                    size: 30,
                    iconSize: 14
                )
                VStack(alignment: .leading, spacing: 1) {
                    Text("系统权限引导中心")
                        .font(.app(.callout, weight: .semibold))
                    Text("授予完全磁盘访问权限后，可深度扫描 Safari、邮件及系统受保护目录缓存")
                        .font(.app(.caption))
                        .foregroundColor(.secondary)
                }
                Spacer()
            }

            // Full Disk Access Status Row
            HStack(spacing: 12) {
                Image(systemName: hasFullDiskAccess ? "checkmark.seal.fill" : "exclamationmark.shield.fill")
                    .font(.app(.title))
                    .foregroundColor(hasFullDiskAccess ? .green : .orange)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text("完全磁盘访问权限")
                            .font(.app(.body, weight: .semibold))
                        ApplePillBadge(
                            text: hasFullDiskAccess ? String(localized: "已授权") : String(localized: "未授权"),
                            tint: hasFullDiskAccess ? .green : .orange
                        )
                    }
                    Text(
                        hasFullDiskAccess
                            ? "已授权，可以扫描 Safari、邮件和各个应用自己的数据文件夹。"
                            : "尚未授予此权限，部分系统目录、浏览器缓存及废纸篓应用残留将无法读取。"
                    )
                    .font(.app(.caption))
                    .foregroundColor(.secondary)
                }

                Spacer()

                Button("前往系统设置") {
                    if let url = SystemPermissionChecker.fullDiskAccessSettingsURL {
                        NSWorkspace.shared.open(url)
                    }
                }
                .font(.app(.caption, weight: .medium))
                .buttonStyle(AppleSecondaryButtonStyle(horizontalPadding: 12, verticalPadding: 6))
            }
            .padding(11)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill((hasFullDiskAccess ? Color.green : Color.orange).opacity(0.08))
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder((hasFullDiskAccess ? Color.green : Color.orange).opacity(0.22), lineWidth: 0.8)
                    )
            )

            privilegedHelperRow

            // Quick Privacy Settings Links
            HStack(spacing: 8) {
                Text("系统隐私快捷入口")
                    .font(.app(.caption, weight: .medium))
                    .foregroundColor(.secondary)

                ForEach(PrivacyDeviceKind.allCases) { kind in
                    Button {
                        PrivacyDeviceMonitor.openSystemPrivacySettings(for: kind)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: kind.iconName)
                                .font(.app(.caption2))
                            Text(kind.title)
                                .font(.app(.caption, weight: .medium))
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                    }
                    .buttonStyle(AppleSecondaryButtonStyle())
                }
                Spacer()
            }
        }
        .padding(14)
        .background(cardSurface)
    }

    // MARK: Privileged Helper Row

    private var helperTint: Color {
        switch helperManager.state {
        case .enabled: return .green
        case .requiresApproval, .notRegistered: return .orange
        case .notBundled: return .secondary
        case .failed: return .red
        }
    }

    private var helperBadgeText: String {
        switch helperManager.state {
        case .enabled: return String(localized: "已启用")
        case .requiresApproval: return String(localized: "等待批准")
        case .notRegistered: return String(localized: "未安装")
        case .notBundled: return String(localized: "不可用")
        case .failed: return String(localized: "安装失败")
        }
    }

    private var helperDetailText: String {
        switch helperManager.state {
        case .enabled:
            return String(localized: "系统缓存、诊断日志与深度内存释放可用。助手只接受 MacBreeze 自身签名的连接，并拒绝经过符号链接的路径。")
        case .requiresApproval:
            return String(localized: "已提交安装，请在「系统设置 → 通用 → 登录项」的「允许在后台」中打开 MacBreeze，然后回到此页。")
        case .notRegistered:
            return String(localized: "可选。安装后才能清理 /Library/Caches、/Library/Logs/DiagnosticReports 与 /var/db/diagnostics，并深度释放内存。")
        case .notBundled:
            return String(localized: "当前不是从打包的 MacBreeze.app 运行（例如 swift run），无法注册特权助手。")
        case .failed(let message):
            return String(localized: "注册失败：\(message)")
        }
    }

    private var privilegedHelperRow: some View {
        HStack(spacing: 12) {
            Image(systemName: helperManager.state == .enabled ? "checkmark.seal.fill" : "lock.trianglebadge.exclamationmark.fill")
                .font(.app(.title))
                .foregroundColor(helperTint)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("特权助手")
                        .font(.app(.body, weight: .semibold))
                    ApplePillBadge(text: helperBadgeText, tint: helperTint)
                }
                Text(helperDetailText)
                    .font(.app(.caption))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer()

            switch helperManager.state {
            case .notRegistered, .failed:
                Button("安装助手") { helperManager.register() }
                    .font(.app(.caption, weight: .medium))
                    .buttonStyle(AppleSecondaryButtonStyle(horizontalPadding: 12, verticalPadding: 6))
            case .requiresApproval:
                HStack(spacing: 6) {
                    Button("打开登录项") { helperManager.openLoginItemsSettings() }
                        .font(.app(.caption, weight: .medium))
                        .buttonStyle(AppleSecondaryButtonStyle(horizontalPadding: 12, verticalPadding: 6))
                    Button("取消安装") { helperManager.unregister() }
                        .font(.app(.caption, weight: .medium))
                        .buttonStyle(AppleSecondaryButtonStyle(horizontalPadding: 12, verticalPadding: 6))
                }
            case .enabled:
                Button("卸载助手") { isConfirmingHelperRemoval = true }
                    .font(.app(.caption, weight: .medium))
                    .buttonStyle(AppleSecondaryButtonStyle(horizontalPadding: 12, verticalPadding: 6))
            case .notBundled:
                EmptyView()
            }
        }
        .padding(11)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(helperTint.opacity(0.08))
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(helperTint.opacity(0.22), lineWidth: 0.8)
                )
        )
    }

    // MARK: - 3. Guard & Alert Preferences

    private var guardAlertsCard: some View {
        // The switches live on the Privacy Guard page (and as quick toggles in the menu bar);
        // this card only summarizes them and links there, so there is one place to change them.
        let enabled = [
            privacySettings.cameraGuardEnabled ? String(localized: "摄像头") : nil,
            privacySettings.microphoneGuardEnabled ? String(localized: "麦克风") : nil,
            privacySettings.screenGuardEnabled ? String(localized: "屏幕录制") : nil,
            privacySettings.highLoadAlertEnabled ? String(localized: "高负载") : nil,
        ].compactMap { $0 }

        return HStack(spacing: 12) {
            AppleSquircleIcon(
                systemName: "bell.badge.fill",
                gradient: ApplePalette.gradient(for: "startup"),
                size: 30,
                iconSize: 14
            )
            VStack(alignment: .leading, spacing: 2) {
                Text("隐私与高负载提醒")
                    .font(.app(.callout, weight: .semibold))
                Text(enabled.isEmpty ? "所有提醒都已关闭" : "已开启：\(enabled.joined(separator: String(localized: "、")))")
                    .font(.app(.caption))
                    .foregroundColor(.secondary)
            }
            Spacer()
            Button("在隐私设备守护中设置") {
                _ = mainViewModel.openFeature(id: "privacy")
            }
            .font(.app(.caption, weight: .medium))
            .buttonStyle(AppleSecondaryButtonStyle(horizontalPadding: 12, verticalPadding: 6))
        }
        .padding(14)
        .background(cardSurface)
    }

    // MARK: - 4. Architecture & About Card

    /// Marketing version from Info.plist; "开发版" when running outside a packaged app.
    private static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? String(localized: "开发版")
    }

    private var aboutArchitectureCard: some View {
        HStack(spacing: 12) {
            Image(systemName: "cpu")
                .font(.app(.title))
                .foregroundColor(.accentColor)
            VStack(alignment: .leading, spacing: 2) {
                Text("MacBreeze \(Self.appVersion)")
                    .font(.app(.body, weight: .semibold))
                Text("扫描和比对都在这台 Mac 上完成，不收集任何数据。关闭主窗口后主程序会完全退出，菜单栏监控单独运行。")
                    .font(.app(.caption))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Button("网站") {
                if let url = URL(string: "https://xmllein.github.io/MacBreeze/") {
                    NSWorkspace.shared.open(url)
                }
            }
            .font(.app(.caption, weight: .medium))
            .buttonStyle(AppleSecondaryButtonStyle(horizontalPadding: 12, verticalPadding: 6))
            Button("反馈问题") {
                if let url = URL(string: "https://github.com/xmllein/MacBreeze/issues") {
                    NSWorkspace.shared.open(url)
                }
            }
            .font(.app(.caption, weight: .medium))
            .buttonStyle(AppleSecondaryButtonStyle(horizontalPadding: 12, verticalPadding: 6))
        }
        .padding(13)
        .background(cardSurface)
    }

    private func settingToggleRow(title: String, subtitle: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.app(.body, weight: .medium))
                    .foregroundColor(.primary)
                Text(subtitle)
                    .font(.app(.caption2))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            // The title is the switch's name for VoiceOver; it is drawn by the text on the left.
            Toggle(title, isOn: isOn)
                .labelsHidden()
                .accessibilityHint(Text(subtitle))
                .toggleStyle(.switch)
                .controlSize(.small)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.primary.opacity(0.03))
        )
        // The subtitle is cut to one line in a narrow window; the pointer shows all of it.
        .help(subtitle)
    }

    private var cardSurface: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(Color(nsColor: .controlBackgroundColor).opacity(0.75))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.8)
            )
    }

    private func refreshSystemStates() {
        menuBarSettings = MenuBarDisplaySettings.load()
        privacySettings = PrivacyGuardSettings.load()
        hasFullDiskAccess = SystemPermissionChecker.hasFullDiskAccess()
        helperManager.refresh()
        mainViewModel.refreshMenuBarAgentStatus()
    }

    private func saveMenuBarSettings() {
        menuBarSettings.save(broadcast: true)
    }
}

/// Samples this Mac's CPU, memory and network every two seconds while Settings is open, so
/// the menu bar preview shows real readings instead of made-up numbers.
@MainActor
final class MenuBarPreviewSampler: ObservableObject {
    @Published private(set) var cpuPercent: Double?
    @Published private(set) var memoryPercent: Double?
    @Published private(set) var uploadBytesPerSec: Double?
    @Published private(set) var downloadBytesPerSec: Double?

    private let cpu = CPUMonitor()
    private let memory = MemoryMonitor()
    private let network = NetworkMonitor()
    private var task: Task<Void, Never>?

    var cpuText: String {
        cpuPercent.map { "\(Int($0.rounded()))%" } ?? "–%"
    }

    var memoryText: String {
        memoryPercent.map { "\(Int($0.rounded()))%" } ?? "–%"
    }

    var uploadText: String {
        "↑ " + (uploadBytesPerSec.map(ByteFormatter.formatCompactSpeed) ?? "–")
    }

    var downloadText: String {
        "↓ " + (downloadBytesPerSec.map(ByteFormatter.formatCompactSpeed) ?? "–")
    }

    func start() {
        guard task == nil else { return }
        // CPU and network readings are differences between two samples, so the first
        // sample only primes them.
        _ = cpu.sampleUsagePercent()
        _ = network.sample()
        memoryPercent = memory.sample().usagePercent
        task = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard !Task.isCancelled, let self else { return }
                self.sample()
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
    }

    private func sample() {
        cpuPercent = cpu.sampleUsagePercent()
        memoryPercent = memory.sample().usagePercent
        let speed = network.sample().current
        uploadBytesPerSec = speed.uploadBytesPerSec
        downloadBytesPerSec = speed.downloadBytesPerSec
    }
}
