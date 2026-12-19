import CoreKit
import DesignKit
import SwiftUI

struct AppSidebarView: View {
    @ObservedObject var viewModel: MainViewModel
    let moduleStore: ModuleViewModelStore
    @State private var hoveredRoute: String?

    private struct SidebarEntry: Identifiable {
        let id: String
        let title: String
        let icon: String
    }

    private let cleanEntries: [SidebarEntry] = [
        SidebarEntry(id: "large_file", title: String(localized: "大文件清理"), icon: "folder.badge.gearshape"),
        SidebarEntry(id: "duplicate_file", title: String(localized: "重复文件清理"), icon: "square.on.square"),
        SidebarEntry(id: "similar_photo", title: String(localized: "相似照片清理"), icon: "photo.on.rectangle.angled"),
        SidebarEntry(id: "space_analyze", title: String(localized: "磁盘空间分析"), icon: "internaldrive"),
    ]

    private let systemEntries: [SidebarEntry] = [
        SidebarEntry(id: "uninstaller", title: String(localized: "应用卸载"), icon: "trash"),
        SidebarEntry(id: "startup", title: String(localized: "开机启动项"), icon: "power.circle"),
        SidebarEntry(id: "privacy", title: String(localized: "隐私设备守护"), icon: "lock.shield"),
        SidebarEntry(id: "network_speed", title: String(localized: "网络测速"), icon: "speedometer"),
        SidebarEntry(id: "hardware", title: String(localized: "硬件信息"), icon: "laptopcomputer"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Clearance for macOS window traffic lights
            Spacer().frame(height: 40)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(spacing: 3) {
                        sidebarRow(
                            id: "home",
                            title: String(localized: "概览"),
                            icon: "house.fill",
                            tint: .accentColor,
                            isSelected: currentRouteID == "home"
                        ) {
                            viewModel.returnHomeKeepingSession()
                        }

                        sidebarRow(
                            id: "smart_scan",
                            title: String(localized: "智能扫描"),
                            icon: "sparkle.magnifyingglass",
                            tint: .blue,
                            isSelected: currentRouteID == "smart_scan"
                        ) {
                            viewModel.openSmartScan()
                        }
                    }

                    sidebarSection(title: String(localized: "空间清理"), entries: cleanEntries)
                    sidebarSection(title: String(localized: "系统优化"), entries: systemEntries)
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 12)
            }

            Divider().opacity(0.45)

            VStack(spacing: 6) {
                sidebarRow(
                    id: "settings",
                    title: String(localized: "设置与权限"),
                    icon: "gearshape.fill",
                    tint: .secondary,
                    isSelected: currentRouteID == "settings"
                ) {
                    _ = viewModel.openFeature(id: "settings")
                }

                if let health = viewModel.quickHealth {
                    HStack(spacing: 5) {
                        Image(systemName: "internaldrive")
                            .font(.app(.caption2))
                            .foregroundColor(.secondary)
                        Text("可用 \(ByteFormatter.formatBytes(health.diskAvailableBytes))")
                            .font(.app(.caption, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundColor(ApplePalette.healthColor(for: health.level))
                        Spacer()
                    }
                    .padding(.horizontal, 10)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 10)
        }
        .frame(width: 192)
        .background(Color(nsColor: .underPageBackgroundColor).opacity(0.82))
    }

    private func sidebarSection(title: String, entries: [SidebarEntry]) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.app(.caption2, weight: .semibold))
                .foregroundColor(.secondary.opacity(0.8))
                .padding(.horizontal, 10)
                .padding(.bottom, 2)

            ForEach(entries) { entry in
                sidebarRow(
                    id: entry.id,
                    title: entry.title,
                    icon: entry.icon,
                    tint: ApplePalette.tint(for: entry.id),
                    isSelected: currentRouteID == entry.id
                ) {
                    _ = viewModel.openFeature(id: entry.id)
                }
            }
        }
    }

    /// The menu shortcut that opens a page, shown in the row's tooltip so it can be learned.
    private static func shortcut(for id: String) -> String? {
        switch id {
        case "home": return "⌘0"
        case "smart_scan": return "⌘1"
        case "settings": return "⌘,"
        default:
            return MacBreezeApp.toolShortcuts.firstIndex { $0.id == id }.map { "⌘\($0 + 2)" }
        }
    }

    private func sidebarRow(
        id: String,
        title: String,
        icon: String,
        tint: Color,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        let isHovered = hoveredRoute == id
        let tooltip = Self.shortcut(for: id).map { "\(title) (\($0))" } ?? title
        return Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: icon)
                    .font(.app(.callout, weight: isSelected ? .semibold : .medium))
                    .foregroundColor(isSelected ? .white : tint)
                    .frame(width: 18)

                Text(title)
                    .font(.app(.body, weight: isSelected ? .semibold : .medium))
                    .foregroundColor(isSelected ? .white : .primary)
                    .lineLimit(1)

                Spacer(minLength: 0)

                activityIndicator(for: id)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(
                        isSelected
                            ? Color.accentColor
                            : (isHovered ? Color.primary.opacity(0.06) : Color.clear)
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(tooltip)
        // VoiceOver says which page is open; the accent fill shows it only to the eye.
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .onHover { hovering in
            hoveredRoute = hovering ? id : (hoveredRoute == id ? nil : hoveredRoute)
        }
    }

    /// A small spinner on tools whose scan or test is still running in the background, so
    /// leaving a page mid-scan is visibly safe.
    @ViewBuilder
    private func activityIndicator(for id: String) -> some View {
        switch id {
        case "smart_scan":
            if viewModel.isSmartScanRunning || viewModel.isCleaning {
                SidebarActivitySpinner()
            }
        case "large_file":
            ModuleActivityIndicator(model: moduleStore.largeFiles) { $0.isScanning }
        case "duplicate_file":
            ModuleActivityIndicator(model: moduleStore.duplicateFiles) { $0.isScanning }
        case "similar_photo":
            ModuleActivityIndicator(model: moduleStore.similarPhotos) { $0.isScanning }
        case "space_analyze":
            ModuleActivityIndicator(model: moduleStore.spaceAnalyzer) { $0.isScanning }
        case "network_speed":
            ModuleActivityIndicator(model: moduleStore.networkSpeed) { $0.isRunning }
        default:
            EmptyView()
        }
    }

    private var currentRouteID: String {
        viewModel.currentRouteID
    }
}

/// Observes one module's view model so only its sidebar row redraws when its state changes.
private struct ModuleActivityIndicator<Model: ObservableObject>: View {
    @ObservedObject var model: Model
    let isActive: @MainActor (Model) -> Bool

    var body: some View {
        if isActive(model) {
            SidebarActivitySpinner()
        }
    }
}

private struct SidebarActivitySpinner: View {
    var body: some View {
        ProgressView()
            .controlSize(.mini)
            .help("正在后台进行")
            .accessibilityLabel("正在后台进行")
    }
}
