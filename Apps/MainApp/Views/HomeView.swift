import CoreKit
import DesignKit
import JunkCleanKit
import SwiftUI

/// The overview page: disk space, the Smart Scan button, every tool and quick scans. It sits
/// in the main window next to the sidebar like every other page.
struct HomeView: View {
    @ObservedObject var viewModel: MainViewModel
    @State private var hoveredFeatureID: String?
    @State private var hoveredQuickCategory: JunkCategory?
    @State private var showMonitorSheet = false

    private let featureColumns = [
        GridItem(.adaptive(minimum: 250), spacing: 14),
    ]

    var body: some View {
        VStack(spacing: 0) {
            ModuleHeaderView(title: String(localized: "概览"), subtitle: headerSubtitle) {
                menuBarStatusButton
            }
            Divider().opacity(0.6)

            if let errorMsg = viewModel.errorBanner {
                InlineStatusBanner(
                    message: errorMsg,
                    kind: .error,
                    autoDismissSeconds: nil,
                    onDismiss: { viewModel.errorBanner = nil }
                )
            }

            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 24) {
                    heroCard

                    VStack(alignment: .leading, spacing: 10) {
                        Text("工具")
                            .font(.app(.callout, weight: .semibold))
                            .foregroundColor(.secondary)
                        LazyVGrid(columns: featureColumns, alignment: .leading, spacing: 8) {
                            ForEach(viewModel.registeredFeatures) { feature in
                                openFeatureItem(feature)
                            }
                        }
                    }

                    quickScanRow
                }
                .padding(24)
                .frame(maxWidth: 960)
                .frame(maxWidth: .infinity)
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            viewModel.refreshMenuBarAgentStatus()
        }
        .sheet(isPresented: $showMonitorSheet) {
            MenuBarMonitorSheet(
                quickHealth: viewModel.quickHealth,
                isMenuBarAgentRunning: viewModel.isMenuBarAgentRunning,
                onLaunchMenuBarAgent: {
                    viewModel.launchMenuBarAgent()
                },
                onClose: {
                    showMonitorSheet = false
                }
            )
        }
    }

    private var headerSubtitle: String {
        guard let health = viewModel.quickHealth else { return String(localized: "欢迎使用 MacBreeze") }
        return String(localized: "\(ByteFormatter.rootVolumeName) · 可用 \(ByteFormatter.formatBytes(health.diskAvailableBytes))")
    }

    private var menuBarStatusButton: some View {
        Button {
            viewModel.refreshMenuBarAgentStatus()
            showMonitorSheet = true
        } label: {
            HStack(spacing: 5) {
                Circle()
                    .fill(viewModel.isMenuBarAgentRunning ? Color.green : Color.secondary.opacity(0.5))
                    .frame(width: 6, height: 6)
                Text(viewModel.isMenuBarAgentRunning ? "菜单栏监控运行中" : "菜单栏监控未启动")
                    .font(.app(.caption, weight: .medium))
                    .foregroundColor(.secondary)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(
                Capsule(style: .continuous)
                    .fill(Color.primary.opacity(0.05))
            )
        }
        .buttonStyle(.plain)
        .help(viewModel.isMenuBarAgentRunning ? "菜单栏监控正在运行" : "查看或启动菜单栏监控")
    }

    // MARK: - Hero

    private var heroCard: some View {
        HStack(alignment: .center, spacing: 22) {
            heroEmblem

            VStack(alignment: .leading, spacing: 8) {
                Text("畅快清理，焕然一新")
                    .font(.app(.title, weight: .semibold, design: .rounded))
                    .foregroundColor(.primary)
                Text(viewModel.quickHealth?.guidanceCopy ?? String(localized: "扫描系统和应用留下的缓存与日志，确认后再清理。"))
                    .font(.app(.body))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let health = viewModel.quickHealth {
                    compactStoragePill(health)
                        .padding(.top, 4)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(spacing: 10) {
                scanButton
                HStack(spacing: 5) {
                    Image(systemName: "checkmark.shield.fill")
                        .font(.app(.caption))
                        .foregroundColor(.green.opacity(0.85))
                    Text("扫描不改动文件 · 删除前都会先问你")
                        .font(.app(.caption))
                        .foregroundColor(.secondary)
                }
            }
        }
        .padding(22)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor).opacity(0.7))
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(
                        RadialGradient(
                            colors: [Color.accentColor.opacity(0.12), Color.clear],
                            center: UnitPoint(x: 0.08, y: 0.3),
                            startRadius: 10,
                            endRadius: 260
                        )
                    )
            }
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.8)
        )
    }

    private var scanButton: some View {
        Button {
            if viewModel.isSmartScanRunning || viewModel.isCleaning {
                viewModel.openSmartScan()
            } else {
                viewModel.startScan()
            }
        } label: {
            HStack(spacing: 8) {
                if viewModel.isSmartScanRunning || viewModel.isCleaning {
                    ProgressView()
                        .controlSize(.small)
                        .tint(.white)
                } else {
                    Image(systemName: "sparkle.magnifyingglass")
                        .font(.app(.callout, weight: .semibold))
                }
                Text(viewModel.isCleaning ? String(localized: "查看清理进度") : (viewModel.isSmartScanRunning ? String(localized: "查看扫描进度") : String(localized: "开始智能扫描")))
                    .font(.app(.headline, weight: .semibold, design: .rounded))
            }
            .foregroundColor(.white)
            .frame(width: 200, height: 40)
            .background(
                ZStack {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color.accentColor.opacity(0.92), Color.accentColor],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: [Color.white.opacity(0.34), Color.white.opacity(0.05)],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: 1
                        )
                }
            )
            .shadow(color: Color.accentColor.opacity(0.3), radius: 12, x: 0, y: 5)
        }
        .buttonStyle(HeroCTAButtonStyle())
        .keyboardShortcut(.defaultAction)
    }

    private var quickScanRow: some View {
        HStack(spacing: 8) {
            Text("只扫一类")
                .font(.app(.caption, weight: .medium))
                .foregroundColor(.secondary)

            quickCategoryChip(.system, title: JunkCategory.system.displayName, icon: "gearshape")
            quickCategoryChip(.application, title: JunkCategory.application.displayName, icon: "square.grid.2x2")
            quickCategoryChip(.browser, title: JunkCategory.browser.displayName, icon: "safari")

            Spacer()
        }
    }

    private var heroEmblem: some View {
        Group {
            if let icon = AppIconLoader.heroIconImage {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 88, height: 88)
                    .shadow(color: Color.black.opacity(0.2), radius: 8, x: 0, y: 4)
            } else {
                AppleSquircleIcon(
                    systemName: "sparkles",
                    gradient: ApplePalette.primaryGradient,
                    size: 84,
                    iconSize: 36
                )
            }
        }
    }

    private func compactStoragePill(_ health: MacQuickHealth) -> some View {
        let ratio = min(1.0, max(0.04, health.diskUsedPercent / 100.0))
        let tint = ApplePalette.healthColor(for: health.level)

        return VStack(spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "internaldrive")
                    .font(.app(.caption2, weight: .medium))
                    .foregroundColor(.secondary)
                Text(ByteFormatter.rootVolumeName)
                    .font(.app(.caption, weight: .medium))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                Spacer()
                Text("可用 \(ByteFormatter.formatBytes(health.diskAvailableBytes))")
                    .font(.app(.caption, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundColor(tint)
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule(style: .continuous)
                        .fill(Color.primary.opacity(0.09))
                    Capsule(style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [tint.opacity(0.95), tint.opacity(0.7)],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: max(6, geo.size.width * ratio))
                }
            }
            .frame(height: 4)
        }
        .frame(maxWidth: 320)
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(0.035))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.75)
                )
        )
    }

    private func openFeatureItem(_ feature: FeatureDescriptor) -> some View {
        let isHovered = hoveredFeatureID == feature.id
        let isReady = feature.stage == .ready
        let accent = ApplePalette.tint(for: feature.id)

        return Button {
            _ = viewModel.openFeature(id: feature.id)
        } label: {
            HStack(spacing: 14) {
                // Sleek Frosted Metallic Icon Badge (No garish plastic boxes, no flicker)
                ZStack {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(
                            isHovered
                                ? accent.opacity(0.14)
                                : Color.primary.opacity(0.045)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .strokeBorder(
                                    isHovered
                                        ? accent.opacity(0.32)
                                        : Color.primary.opacity(0.09),
                                    lineWidth: 0.85
                                )
                        )

                    Image(systemName: feature.iconName)
                        .font(.app(.title, weight: .medium))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(isHovered || isReady ? accent : Color.primary.opacity(0.78))
                }
                .frame(width: 42, height: 42)

                VStack(alignment: .leading, spacing: 4) {
                    Text(feature.title)
                        .font(.app(.callout, weight: .semibold))
                        .foregroundColor(.primary)
                        .lineLimit(1)

                    Text(feature.subtitle)
                        .font(.app(.caption))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                Image(systemName: "chevron.right")
                    .font(.app(.caption2, weight: .semibold))
                    .foregroundColor(.secondary)
                    .opacity(isHovered ? 0.65 : 0.0)
                    .offset(x: isHovered ? 0 : -4)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 12)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(isHovered ? Color.primary.opacity(0.048) : Color.clear)
            )
            .animation(.easeOut(duration: 0.14), value: isHovered)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // Calm, instant hover highlight — ZERO scaleEffect, ZERO layout shift, ZERO flicker
        .onHover { hovering in
            if hovering {
                hoveredFeatureID = feature.id
            } else if hoveredFeatureID == feature.id {
                hoveredFeatureID = nil
            }
        }
    }

    private func quickCategoryChip(_ category: JunkCategory, title: String, icon: String) -> some View {
        let isHovered = hoveredQuickCategory == category
        return Button {
            viewModel.startScan(category: category)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.app(.caption2, weight: .medium))
                Text(title)
                    .font(.app(.caption, weight: .medium))
            }
            .foregroundColor(isHovered ? .accentColor : .secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 4.5)
            .background(
                Capsule(style: .continuous)
                    .fill(isHovered ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.05))
            )
            .animation(.easeOut(duration: 0.14), value: isHovered)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if hovering {
                hoveredQuickCategory = category
            } else if hoveredQuickCategory == category {
                hoveredQuickCategory = nil
            }
        }
    }
}

// MARK: - Subtle Non-Flickering Press Style for Hero CTA

private struct HeroCTAButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        HeroCTAButtonBody(configuration: configuration)
    }

    private struct HeroCTAButtonBody: View {
        let configuration: Configuration
        @State private var isHovered = false

        var body: some View {
            configuration.label
                .brightness(configuration.isPressed ? -0.05 : (isHovered ? 0.05 : 0))
                .opacity(configuration.isPressed ? 0.92 : 1.0)
                .scaleEffect(configuration.isPressed ? 0.98 : 1.0)
                .animation(.spring(response: 0.2, dampingFraction: 0.78), value: configuration.isPressed)
                .animation(.easeOut(duration: 0.14), value: isHovered)
                .onHover { hovering in
                    isHovered = hovering
                }
        }
    }
}

// MARK: - Menu Bar Monitor Sheet

/// Explains the menu bar monitor and starts it if it is not running. Every tool on the home
/// grid opens its own page directly, so this is the only sheet the home screen shows.
private struct MenuBarMonitorSheet: View {
    let quickHealth: MacQuickHealth?
    let isMenuBarAgentRunning: Bool
    let onLaunchMenuBarAgent: () -> Void
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.green.opacity(0.12))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(Color.green.opacity(0.24), lineWidth: 0.85)
                        )
                    Image(systemName: "gauge.with.dots.needle.67percent")
                        .font(.app(.title, weight: .medium))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(Color.green)
                }
                .frame(width: 48, height: 48)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text("状态栏监控")
                            .font(.app(.title, weight: .semibold, design: .rounded))
                        ApplePillBadge(
                            text: isMenuBarAgentRunning ? String(localized: "运行中") : String(localized: "未启动"),
                            tint: isMenuBarAgentRunning ? .green : .secondary
                        )
                    }
                    Text("在菜单栏查看 CPU、内存、网速和隐私提醒")
                        .font(.app(.body))
                        .foregroundColor(.secondary)
                }

                Spacer()
            }

            Divider().opacity(0.5)

            VStack(alignment: .leading, spacing: 10) {
                Text(
                    isMenuBarAgentRunning
                        ? "状态栏监控正在运行。点击屏幕右上角菜单栏里的 MacBreeze 指标，可以查看 CPU、内存压力、网速，以及摄像头、麦克风和录屏的调用提醒。"
                        : "状态栏监控没有运行。启动后，即使关闭这个窗口，它也会留在菜单栏里显示系统指标，并提醒摄像头、麦克风和录屏的调用。"
                )
                .font(.app(.body))
                .foregroundColor(.secondary)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)

                if let health = quickHealth {
                    HStack(spacing: 12) {
                        miniStatBox(title: String(localized: "内存占用"), value: "\(Int(health.memoryUsedPercent.rounded()))%", tint: .orange)
                        miniStatBox(title: String(localized: "磁盘可用"), value: ByteFormatter.formatBytes(health.diskAvailableBytes), tint: .blue)
                    }
                    .padding(.top, 4)
                }
            }

            HStack {
                Spacer()

                if isMenuBarAgentRunning {
                    Button("好") {
                        onClose()
                    }
                    .keyboardShortcut(.defaultAction)
                    .font(.app(.body, weight: .semibold))
                    .buttonStyle(ApplePrimaryButtonStyle(horizontalPadding: 18, verticalPadding: 7))
                } else {
                    Button("关闭") {
                        onClose()
                    }
                    .font(.app(.body, weight: .medium))
                    .buttonStyle(AppleSecondaryButtonStyle(horizontalPadding: 14, verticalPadding: 7))

                    Button {
                        onLaunchMenuBarAgent()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "play.fill")
                                .font(.app(.caption, weight: .semibold))
                            Text("启动状态栏监控")
                                .font(.app(.body, weight: .semibold))
                        }
                    }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(ApplePrimaryButtonStyle(gradient: ApplePalette.mintGradient, horizontalPadding: 16, verticalPadding: 7))
                }
            }
            .padding(.top, 4)
        }
        .padding(24)
        .frame(width: 410)
        // Esc closes it whether or not the monitor is running (only 关闭 had it before).
        .closesOnEscape(onClose)
        .background(.regularMaterial)
    }

    private func miniStatBox(title: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.app(.caption))
                .foregroundColor(.secondary)
            Text(value)
                .font(.app(.headline, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundColor(tint)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(0.04))
        )
    }
}
