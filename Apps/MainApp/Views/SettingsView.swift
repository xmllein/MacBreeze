import AppKit
import CoreKit
import PrivacyGuardKit
import SwiftUI

struct SettingsView: View {
    @ObservedObject var mainViewModel: MainViewModel
    let onBack: () -> Void

    @State private var menuBarSettings: MenuBarDisplaySettings = MenuBarDisplaySettings.load()
    @State private var privacySettings: PrivacyGuardSettings = PrivacyGuardSettings.load()
    @State private var hasFullDiskAccess: Bool = SystemPermissionChecker.hasFullDiskAccess()
    @State private var statusBanner: String?
    @StateObject private var helperManager = PrivilegedHelperManager()

    var body: some View {
        VStack(spacing: 0) {
            ModuleHeaderView(
                title: "偏好设置与权限中心",
                subtitle: "定制顶部菜单栏宽度、系统权限授权与后台守护策略",
                onBack: onBack
            ) {
                Button {
                    refreshSystemStates()
                    statusBanner = "已刷新系统权限与状态栏运行状态"
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11, weight: .semibold))
                        Text("重新检测")
                            .font(.system(size: 11.5, weight: .medium))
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
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            // The user may come back from System Settings → Login Items after approving the helper.
            helperManager.refresh()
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
                        .font(.system(size: 13.5, weight: .semibold))
                    Text("关闭不需要的指标可显著节省刘海屏 MacBook 菜单栏空间，修改立即实时生效")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }
                Spacer()
                ApplePillBadge(
                    text: "约占 \(Int(menuBarSettings.estimatedStatusItemWidth)) pt",
                    tint: menuBarSettings.estimatedStatusItemWidth <= 96 ? .green : .blue
                )
            }

            // Live Menu Bar Preview Strip
            HStack {
                Text("菜单栏实时预览")
                    .font(.system(size: 11, weight: .medium))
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
                    title: "显示 CPU 负载",
                    subtitle: "实时处理器占用百分比",
                    isOn: Binding(
                        get: { menuBarSettings.showCPU },
                        set: { menuBarSettings.showCPU = $0; saveMenuBarSettings() }
                    )
                )
                settingToggleRow(
                    title: "显示内存占用",
                    subtitle: "压力过高自动标橙提醒",
                    isOn: Binding(
                        get: { menuBarSettings.showMemory },
                        set: { menuBarSettings.showMemory = $0; saveMenuBarSettings() }
                    )
                )
                settingToggleRow(
                    title: "显示实时网速",
                    subtitle: "上传与下载上下双行速率",
                    isOn: Binding(
                        get: { menuBarSettings.showNetworkSpeed },
                        set: { menuBarSettings.showNetworkSpeed = $0; saveMenuBarSettings() }
                    )
                )
                settingToggleRow(
                    title: "刘海屏紧凑模式",
                    subtitle: "隐藏文字标签，缩小列宽",
                    isOn: Binding(
                        get: { menuBarSettings.compactMode },
                        set: { menuBarSettings.compactMode = $0; saveMenuBarSettings() }
                    )
                )
                settingToggleRow(
                    title: "隐私调用红点指示",
                    subtitle: "摄像头/麦克风被调用时右上角亮红点",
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
                        .font(.system(size: 11.5))
                        .foregroundColor(.secondary)
                }
                Spacer()
                if !mainViewModel.isMenuBarAgentRunning {
                    Button {
                        mainViewModel.launchMenuBarAgent()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "play.fill").font(.system(size: 10))
                            Text("立即启动菜单栏监控").font(.system(size: 11.5, weight: .semibold))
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
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.primary)
                } else {
                    if menuBarSettings.showCPU {
                        VStack(spacing: 0) {
                            Text("18%")
                                .font(.system(size: 10, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                            if !menuBarSettings.compactMode {
                                Text("CPU")
                                    .font(.system(size: 7, weight: .medium))
                                    .foregroundColor(.secondary)
                            }
                        }
                    }
                    if menuBarSettings.showCPU && (menuBarSettings.showMemory || menuBarSettings.showNetworkSpeed) {
                        Rectangle().fill(Color.primary.opacity(0.18)).frame(width: 1, height: 13)
                    }
                    if menuBarSettings.showMemory {
                        VStack(spacing: 0) {
                            Text("54%")
                                .font(.system(size: 10, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                            if !menuBarSettings.compactMode {
                                Text("MEM")
                                    .font(.system(size: 7, weight: .medium))
                                    .foregroundColor(.secondary)
                            }
                        }
                    }
                    if menuBarSettings.showMemory && menuBarSettings.showNetworkSpeed {
                        Rectangle().fill(Color.primary.opacity(0.18)).frame(width: 1, height: 13)
                    }
                    if menuBarSettings.showNetworkSpeed {
                        VStack(alignment: .leading, spacing: 0) {
                            Text("↑ 12 K/s")
                            Text("↓ 1.8 M/s")
                        }
                        .font(.system(size: 8, weight: .medium, design: .rounded))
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
                        .font(.system(size: 13.5, weight: .semibold))
                    Text("授予完全磁盘访问权限后，可深度扫描 Safari、邮件及系统受保护目录缓存")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }
                Spacer()
            }

            // Full Disk Access Status Row
            HStack(spacing: 12) {
                Image(systemName: hasFullDiskAccess ? "checkmark.seal.fill" : "exclamationmark.shield.fill")
                    .font(.system(size: 20))
                    .foregroundColor(hasFullDiskAccess ? .green : .orange)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text("完全磁盘访问权限 (Full Disk Access)")
                            .font(.system(size: 12.5, weight: .semibold))
                        ApplePillBadge(
                            text: hasFullDiskAccess ? "已授权" : "未授权",
                            tint: hasFullDiskAccess ? .green : .orange
                        )
                    }
                    Text(
                        hasFullDiskAccess
                            ? "已具备完整目录扫描与深度清理能力，Safari/Mail 及应用沙盒残留均可正常检测。"
                            : "尚未授予此权限，部分系统目录、浏览器缓存及废纸篓应用残留将无法读取。"
                    )
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                }

                Spacer()

                Button("前往系统设置") {
                    if let url = SystemPermissionChecker.fullDiskAccessSettingsURL {
                        NSWorkspace.shared.open(url)
                    }
                }
                .font(.system(size: 11.5, weight: .medium))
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
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.secondary)

                ForEach(PrivacyDeviceKind.allCases) { kind in
                    Button {
                        PrivacyDeviceMonitor.openSystemPrivacySettings(for: kind)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: kind.iconName)
                                .font(.system(size: 10.5))
                            Text(kind.title)
                                .font(.system(size: 11, weight: .medium))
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
        case .enabled: return "已启用"
        case .requiresApproval: return "等待批准"
        case .notRegistered: return "未安装"
        case .notBundled: return "不可用"
        case .failed: return "安装失败"
        }
    }

    private var helperDetailText: String {
        switch helperManager.state {
        case .enabled:
            return "系统缓存、诊断日志与深度内存释放可用。助手只接受 MacBreeze 自身签名的连接，并拒绝经过符号链接的路径。"
        case .requiresApproval:
            return "已提交安装，请在「系统设置 → 通用 → 登录项」的「允许在后台」中打开 MacBreeze，然后回到此页。"
        case .notRegistered:
            return "可选。安装后才能清理 /Library/Caches、/Library/Logs/DiagnosticReports 与 /var/db/diagnostics，并深度释放内存。"
        case .notBundled:
            return "当前不是从打包的 MacBreeze.app 运行（例如 swift run），无法注册特权助手。"
        case .failed(let message):
            return "注册失败：\(message)"
        }
    }

    private var privilegedHelperRow: some View {
        HStack(spacing: 12) {
            Image(systemName: helperManager.state == .enabled ? "checkmark.seal.fill" : "lock.trianglebadge.exclamationmark.fill")
                .font(.system(size: 20))
                .foregroundColor(helperTint)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("特权助手 (Privileged Helper)")
                        .font(.system(size: 12.5, weight: .semibold))
                    ApplePillBadge(text: helperBadgeText, tint: helperTint)
                }
                Text(helperDetailText)
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer()

            switch helperManager.state {
            case .notRegistered, .failed:
                Button("安装助手") { helperManager.register() }
                    .font(.system(size: 11.5, weight: .medium))
                    .buttonStyle(AppleSecondaryButtonStyle(horizontalPadding: 12, verticalPadding: 6))
            case .requiresApproval:
                HStack(spacing: 6) {
                    Button("打开登录项") { helperManager.openLoginItemsSettings() }
                        .font(.system(size: 11.5, weight: .medium))
                        .buttonStyle(AppleSecondaryButtonStyle(horizontalPadding: 12, verticalPadding: 6))
                    Button("取消安装") { helperManager.unregister() }
                        .font(.system(size: 11.5, weight: .medium))
                        .buttonStyle(AppleSecondaryButtonStyle(horizontalPadding: 12, verticalPadding: 6))
                }
            case .enabled:
                Button("卸载助手") { helperManager.unregister() }
                    .font(.system(size: 11.5, weight: .medium))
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
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                AppleSquircleIcon(
                    systemName: "bell.badge.fill",
                    gradient: ApplePalette.gradient(for: "startup"),
                    size: 30,
                    iconSize: 14
                )
                VStack(alignment: .leading, spacing: 1) {
                    Text("隐私与高负载守护")
                        .font(.system(size: 13.5, weight: .semibold))
                    Text("与顶部菜单栏实时双向同步，关闭主窗口后仍由菜单栏进程持续守护")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }
                Spacer()
            }

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 10) {
                settingToggleRow(
                    title: "摄像头调用提醒",
                    subtitle: "CoreMediaIO 硬件状态实时监测",
                    isOn: Binding(
                        get: { privacySettings.cameraGuardEnabled },
                        set: { privacySettings.cameraGuardEnabled = $0; savePrivacySettings() }
                    )
                )
                settingToggleRow(
                    title: "麦克风调用提醒",
                    subtitle: "CoreAudio 输入设备占用监测",
                    isOn: Binding(
                        get: { privacySettings.microphoneGuardEnabled },
                        set: { privacySettings.microphoneGuardEnabled = $0; savePrivacySettings() }
                    )
                )
                settingToggleRow(
                    title: "屏幕录制守护",
                    subtitle: "监测录屏与共享屏幕状态",
                    isOn: Binding(
                        get: { privacySettings.screenGuardEnabled },
                        set: { privacySettings.screenGuardEnabled = $0; savePrivacySettings() }
                    )
                )
                settingToggleRow(
                    title: "高负载状态提醒",
                    subtitle: "CPU 或内存连续 ≥ 90% 时弹出提示",
                    isOn: Binding(
                        get: { privacySettings.highLoadAlertEnabled },
                        set: { privacySettings.highLoadAlertEnabled = $0; savePrivacySettings() }
                    )
                )
            }
        }
        .padding(14)
        .background(cardSurface)
    }

    // MARK: - 4. Architecture & About Card

    private var aboutArchitectureCard: some View {
        HStack(spacing: 12) {
            Image(systemName: "cpu")
                .font(.system(size: 18))
                .foregroundColor(.accentColor)
            VStack(alignment: .leading, spacing: 2) {
                Text("MacBreeze · 原生 Swift 6 三进程低内存架构")
                    .font(.system(size: 12.5, weight: .semibold))
                Text("主程序关闭窗口即彻底退出释放 0 MB；菜单栏监控独立驻留 (~15 MB)；所有照片与文件比对 100% 本地离线完成。")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            }
            Spacer()
        }
        .padding(13)
        .background(cardSurface)
    }

    private func settingToggleRow(title: String, subtitle: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.primary)
                Text(subtitle)
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.primary.opacity(0.03))
        )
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

    private func savePrivacySettings() {
        privacySettings.save()
        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name("com.macbreeze.privacySettingsChanged"),
            object: nil,
            userInfo: nil,
            deliverImmediately: true
        )
    }
}
