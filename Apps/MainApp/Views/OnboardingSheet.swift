import AppKit
import CoreKit
import DesignKit
import SwiftUI

/// First-launch guide. Without Full Disk Access, the privileged helper or the menu bar monitor,
/// scans quietly come back incomplete, and those switches otherwise live only in Settings.
/// Shown once; everything here can be changed later in Settings & Permissions.
struct OnboardingSheet: View {
    @ObservedObject var viewModel: MainViewModel
    let onFinish: () -> Void

    @State private var hasFullDiskAccess = SystemPermissionChecker.hasFullDiskAccess()
    @StateObject private var helperManager = PrivilegedHelperManager()

    static let completedKey = "onboarding.completed.v1"

    static var isCompleted: Bool {
        UserDefaults.standard.bool(forKey: completedKey)
    }

    static func markCompleted() {
        UserDefaults.standard.set(true, forKey: completedKey)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                if let icon = AppIconLoader.heroIconImage {
                    Image(nsImage: icon)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 52, height: 52)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("欢迎使用 MacBreeze")
                        .font(.app(.title, weight: .semibold, design: .rounded))
                    Text("开始之前，花一分钟完成下面几项设置，扫描结果会更完整。都可以稍后在「设置与权限」里修改。")
                        .font(.app(.body))
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            VStack(spacing: 10) {
                setupRow(
                    icon: "externaldrive.badge.checkmark",
                    title: String(localized: "完全磁盘访问权限"),
                    detail: hasFullDiskAccess
                        ? String(localized: "已授权，可以扫描 Safari、邮件等受保护位置的缓存。")
                        : String(localized: "建议开启。不开启时，Safari、邮件和部分应用的缓存读取不到，扫描结果会偏少。在系统设置里打开 MacBreeze 的开关后回到这里。"),
                    isDone: hasFullDiskAccess,
                    isOptional: false
                ) {
                    if !hasFullDiskAccess {
                        Button("打开系统设置") {
                            if let url = SystemPermissionChecker.fullDiskAccessSettingsURL {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        .buttonStyle(AppleSecondaryButtonStyle(horizontalPadding: 12, verticalPadding: 6))
                    }
                }

                setupRow(
                    icon: "lock.shield",
                    title: String(localized: "特权助手"),
                    detail: helperDetail,
                    isDone: helperManager.state == .enabled,
                    isOptional: true
                ) {
                    switch helperManager.state {
                    case .notRegistered, .failed:
                        Button("安装") { helperManager.register() }
                            .buttonStyle(AppleSecondaryButtonStyle(horizontalPadding: 12, verticalPadding: 6))
                    case .requiresApproval:
                        Button("打开登录项") { helperManager.openLoginItemsSettings() }
                            .buttonStyle(AppleSecondaryButtonStyle(horizontalPadding: 12, verticalPadding: 6))
                    case .enabled, .notBundled:
                        EmptyView()
                    }
                }

                setupRow(
                    icon: "menubar.rectangle",
                    title: String(localized: "菜单栏监控"),
                    detail: viewModel.isMenuBarAgentRunning
                        ? String(localized: "正在运行。关闭主窗口后，它会留在菜单栏显示 CPU、内存、网速，并提醒摄像头和麦克风的使用。")
                        : String(localized: "可选。启动后，关闭主窗口它也会留在菜单栏，显示 CPU、内存、网速，并提醒摄像头和麦克风的使用。"),
                    isDone: viewModel.isMenuBarAgentRunning,
                    isOptional: true
                ) {
                    if !viewModel.isMenuBarAgentRunning {
                        Button("启动") { viewModel.launchMenuBarAgent() }
                            .buttonStyle(AppleSecondaryButtonStyle(horizontalPadding: 12, verticalPadding: 6))
                    }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Label("删除之前都会先问你", systemImage: "hand.raised")
                    .font(.app(.body, weight: .semibold))
                Text("每个工具都是先扫描、列出结果，等你勾选并确认后才删除。智能扫描清理的缓存和日志会直接删除，不进废纸篓；大文件、重复文件、相似照片和卸载的应用会移到废纸篓，可以恢复。")
                    .font(.app(.caption))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.primary.opacity(0.04))
            )

            HStack {
                Spacer()
                Button("开始使用") {
                    onFinish()
                }
                .font(.app(.body, weight: .semibold))
                .buttonStyle(ApplePrimaryButtonStyle(horizontalPadding: 20, verticalPadding: 7))
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 500)
        .closesOnEscape(onFinish)
        .font(.app(.caption, weight: .medium))
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            // The user comes back from System Settings after flipping a switch.
            refresh()
        }
        .onAppear { refresh() }
    }

    private var helperDetail: String {
        switch helperManager.state {
        case .enabled:
            return String(localized: "已安装，可以清理系统缓存和诊断日志。")
        case .requiresApproval:
            return String(localized: "已提交安装。请在「系统设置 → 通用 → 登录项」的「允许在后台」里打开 MacBreeze。")
        case .notRegistered:
            return String(localized: "可选。只有清理系统级缓存（/Library/Caches、诊断日志）时需要；不安装时这些项目会被跳过。")
        case .notBundled:
            return String(localized: "当前不是从打包的 MacBreeze.app 运行，无法安装。")
        case .failed(let message):
            return String(localized: "安装失败：\(message)")
        }
    }

    private func refresh() {
        hasFullDiskAccess = SystemPermissionChecker.hasFullDiskAccess()
        helperManager.refresh()
        viewModel.refreshMenuBarAgentStatus()
    }

    private func setupRow<Action: View>(
        icon: String,
        title: String,
        detail: String,
        isDone: Bool,
        isOptional: Bool,
        @ViewBuilder action: () -> Action
    ) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: isDone ? "checkmark.circle.fill" : icon)
                .font(.app(.title))
                .foregroundColor(isDone ? .green : .accentColor)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.app(.callout, weight: .semibold))
                    if isDone {
                        ApplePillBadge(text: String(localized: "已完成"), tint: .green)
                    } else if isOptional {
                        ApplePillBadge(text: String(localized: "可选"), tint: .secondary)
                    } else {
                        ApplePillBadge(text: String(localized: "建议"), tint: .orange)
                    }
                }
                Text(detail)
                    .font(.app(.caption, weight: .regular))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            action()
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.8)
        )
    }
}
