import CoreKit
import JunkCleanKit
import SwiftUI

struct HomeView: View {
    @ObservedObject var viewModel: MainViewModel
    @ObservedObject var windowAnimator: MainWindowAnimator
    @State private var hoveredFeatureID: String?
    @State private var hoveredQuickCategory: JunkCategory?
    @State private var isToggleHovered = false
    @State private var isSettingsHovered = false
    @State private var activeFeatureSheet: FeatureDescriptor?

    private let featureColumns = [
        GridItem(.flexible(), spacing: 20),
        GridItem(.flexible(), spacing: 20),
    ]

    var body: some View {
        VStack(spacing: 0) {
            if let errorMsg = viewModel.errorBanner {
                InlineStatusBanner(
                    message: errorMsg,
                    kind: .error,
                    autoDismissSeconds: nil,
                    onDismiss: { viewModel.errorBanner = nil }
                )
            }

            GeometryReader { geo in
                let leftWidth = HomeLayout.compactWidth

                if windowAnimator.isFullScreen {
                    HStack(spacing: 0) {
                        leftHeroPanel
                            .frame(width: leftWidth, height: geo.size.height)

                        if viewModel.isExpandedToolbox {
                            Rectangle()
                                .fill(Color.primary.opacity(0.08))
                                .frame(width: 1)

                            rightFeatureCanvas
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .transition(.move(edge: .trailing).combined(with: .opacity))
                        }
                    }
                    .frame(width: geo.size.width, height: geo.size.height, alignment: .leading)
                    .animation(.spring(response: 0.36, dampingFraction: 0.88), value: viewModel.isExpandedToolbox)
                } else {
                    let visibleRightWidth = max(0, geo.size.width - leftWidth)
                    let drawerWidth = max(windowAnimator.drawerReferenceWidth, visibleRightWidth)
                    let progress = drawerWidth > 0 ? min(1.0, visibleRightWidth / drawerWidth) : 0.0
                    let drawerOpacity = 0.28 + 0.72 * min(1.0, progress * 1.45)

                    ZStack(alignment: .leading) {
                        // Layer 0 (behind left hero): fixed-width drawer pinned to trailing edge.
                        // As the NSWindow expands/collapses, the drawer glides smoothly out from / back behind leftHeroPanel.
                        if windowAnimator.isDrawerMounted {
                            rightFeatureCanvas
                                .frame(width: drawerWidth, height: geo.size.height)
                                .opacity(drawerOpacity)
                                .frame(width: visibleRightWidth, height: geo.size.height, alignment: .trailing)
                                .clipped()
                                .offset(x: leftWidth)
                                .allowsHitTesting(viewModel.isExpandedToolbox && !windowAnimator.isAnimating)
                        }

                        // Layer 1 (on top): stationary fixed-width left hero panel + dynamic seam shadow/divider.
                        leftHeroPanel
                            .frame(width: leftWidth, height: geo.size.height)
                            .overlay(alignment: .trailing) {
                                if visibleRightWidth > 0.5 {
                                    ZStack(alignment: .leading) {
                                        Rectangle()
                                            .fill(Color.primary.opacity(0.08 * min(1.0, progress * 2.0)))
                                            .frame(width: 1)

                                        // Soft cast shadow onto the sliding drawer while in motion; fades to 0 when settled.
                                        LinearGradient(
                                            colors: [
                                                Color.black.opacity(0.15 * (1.0 - progress) * min(1.0, progress * 4.0)),
                                                Color.clear,
                                            ],
                                            startPoint: .leading,
                                            endPoint: .trailing
                                        )
                                        .frame(width: 20)
                                        .offset(x: 1)
                                        .allowsHitTesting(false)
                                    }
                                    .frame(width: 1, alignment: .leading)
                                }
                            }
                    }
                    .frame(width: geo.size.width, height: geo.size.height, alignment: .leading)
                }
            }
        }
        .onAppear {
            viewModel.refreshMenuBarAgentStatus()
        }
        .sheet(item: $activeFeatureSheet) { feature in
            FeatureDetailSheet(
                feature: feature,
                quickHealth: viewModel.quickHealth,
                isMenuBarAgentRunning: viewModel.isMenuBarAgentRunning,
                onLaunchMenuBarAgent: {
                    viewModel.launchMenuBarAgent()
                },
                onStartSmartScan: {
                    activeFeatureSheet = nil
                    viewModel.startScan()
                },
                onClose: {
                    activeFeatureSheet = nil
                }
            )
        }
    }

    // MARK: - Left Hero Panel (Apple-grade 3D Emblem + Elevated CTA)

    private var leftHeroPanel: some View {
        ZStack {
            // Subtle layered atmospheric backdrop (adapts cleanly to Light & Dark mode)
            LinearGradient(
                colors: [
                    Color(nsColor: .underPageBackgroundColor),
                    Color(nsColor: .windowBackgroundColor).opacity(0.92),
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            // Delicate sapphire ambient light behind the 3D icon
            RadialGradient(
                colors: [
                    Color.accentColor.opacity(0.14),
                    Color.cyan.opacity(0.05),
                    Color.clear,
                ],
                center: UnitPoint(x: 0.5, y: 0.34),
                startRadius: 12,
                endRadius: 175
            )
            .allowsHitTesting(false)

            VStack(spacing: 0) {
                // Clearance for macOS traffic lights
                Spacer().frame(height: 46)

                Spacer(minLength: 10)

                // Sculptural 3D macOS App Icon
                heroEmblem

                // Crisp Editorial Headline & Dynamic Subtitle
                VStack(spacing: 7) {
                    Text("畅快清理，焕然一新")
                        .font(.system(size: 22, weight: .semibold, design: .rounded))
                        .foregroundColor(.primary)
                        .tracking(0.3)

                    Text("欢迎使用 MacBreeze")
                        .font(.system(size: 12.5, weight: .regular))
                        .foregroundColor(.secondary)
                }
                .padding(.top, 20)

                // Minimalist macOS Storage Hairline Indicator
                if let health = viewModel.quickHealth {
                    compactStoragePill(health)
                        .padding(.top, 18)
                }

                // Elevated Primary CTA Button
                Button {
                    viewModel.startScan()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "sparkle.magnifyingglass")
                            .font(.system(size: 14, weight: .semibold))
                        Text("开始扫描")
                            .font(.system(size: 15, weight: .semibold, design: .rounded))
                            .tracking(0.4)
                    }
                    .foregroundColor(.white)
                    .frame(width: 208, height: 42)
                    .background(
                        ZStack {
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: [
                                            Color(red: 0.08, green: 0.56, blue: 1.0),
                                            Color(red: 0.02, green: 0.43, blue: 0.94),
                                        ],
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
                    .shadow(color: Color.accentColor.opacity(0.34), radius: 14, x: 0, y: 6)
                }
                .buttonStyle(HeroCTAButtonStyle())
                .keyboardShortcut(.defaultAction)
                .padding(.top, 24)

                // Calm Safety Reassurance
                HStack(spacing: 5) {
                    Image(systemName: "checkmark.shield.fill")
                        .font(.system(size: 10.5))
                        .foregroundColor(.green.opacity(0.85))
                    Text("只读扫描 · 绝不触碰个人文档")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary.opacity(0.85))
                }
                .padding(.top, 12)

                Spacer(minLength: 16)

                // Quiet Utility Footer
                HStack(spacing: 8) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            viewModel.isExpandedToolbox.toggle()
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: viewModel.isExpandedToolbox ? "sidebar.right" : "rectangle.grid.2x2")
                                .font(.system(size: 11, weight: .medium))
                                .frame(width: 13)
                            Text(viewModel.isExpandedToolbox ? "精简模式" : "展开工具")
                                .font(.system(size: 11, weight: .medium))
                        }
                        .foregroundColor(isToggleHovered ? .primary : .secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            Capsule(style: .continuous)
                                .fill(Color.primary.opacity(isToggleHovered ? 0.10 : 0.05))
                        )
                        .animation(.easeOut(duration: 0.14), value: isToggleHovered)
                    }
                    .buttonStyle(.plain)
                    .help(viewModel.isExpandedToolbox ? "收起右侧工具面板" : "展开右侧工具面板")
                    .onHover { hovering in
                        isToggleHovered = hovering
                    }

                    Spacer()

                    Button {
                        _ = viewModel.openFeature(id: "settings")
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "gearshape")
                                .font(.system(size: 11, weight: .medium))
                            Text("设置")
                                .font(.system(size: 11, weight: .medium))
                        }
                        .foregroundColor(isSettingsHovered ? .primary : .secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            Capsule(style: .continuous)
                                .fill(Color.primary.opacity(isSettingsHovered ? 0.10 : 0.05))
                        )
                        .animation(.easeOut(duration: 0.14), value: isSettingsHovered)
                    }
                    .buttonStyle(.plain)
                    .help("偏好设置与权限中心 (⌘,)")
                    .onHover { hovering in
                        isSettingsHovered = hovering
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 16)
            }
        }
    }

    private var heroEmblem: some View {
        Group {
            if let icon = AppIconLoader.heroIconImage {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 132, height: 132)
                    .shadow(color: Color.black.opacity(0.24), radius: 12, x: 0, y: 6)
            } else {
                AppleSquircleIcon(
                    systemName: "sparkles",
                    gradient: ApplePalette.primaryGradient,
                    size: 112,
                    iconSize: 48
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
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundColor(.secondary)
                Text(ByteFormatter.rootVolumeName)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                Spacer()
                Text("可用 \(ByteFormatter.formatBytes(health.diskAvailableBytes))")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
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
        .frame(width: 212)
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

    // MARK: - Right Open Feature Canvas (Airy 2x4 Grid, Zero Heavy Boxes, Zero Flicker)

    private var rightFeatureCanvas: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Subtle Top Header
            HStack(alignment: .center) {
                Text("工具与清理")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.secondary)
                Spacer()
                Button {
                    viewModel.refreshMenuBarAgentStatus()
                    activeFeatureSheet = FeatureDescriptor(
                        id: "monitor",
                        iconName: "gauge.with.dots.needle.67percent",
                        title: "状态栏监控",
                        subtitle: "常驻查看 CPU、内存、网速与隐私守护",
                        stage: .ready
                    )
                } label: {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(viewModel.isMenuBarAgentRunning ? Color.green : Color.secondary.opacity(0.5))
                            .frame(width: 6, height: 6)
                        Text(viewModel.isMenuBarAgentRunning ? "状态栏运行中" : "状态栏未启动")
                            .font(.system(size: 11, weight: .medium))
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
                .help(viewModel.isMenuBarAgentRunning ? "顶部状态栏监控正在后台运行" : "点击查看或启动顶部状态栏监控")
            }
            .padding(.horizontal, 34)
            .padding(.top, 28)
            .padding(.bottom, 10)

            Spacer(minLength: 4)

            // Open, Borderless 2x4 Feature Grid (matches reference composition with refined macOS aesthetics)
            LazyVGrid(columns: featureColumns, spacing: 18) {
                ForEach(viewModel.registeredFeatures) { feature in
                    openFeatureItem(feature)
                }
            }
            .padding(.horizontal, 26)

            Spacer(minLength: 10)

            // Refined Bottom Quick-Scan Bar (Actionable Shortcuts)
            HStack(spacing: 8) {
                Text("快速定向扫描")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.secondary.opacity(0.8))

                quickCategoryChip(.system, title: "系统日志", icon: "gearshape")
                quickCategoryChip(.application, title: "应用缓存", icon: "square.grid.2x2")
                quickCategoryChip(.browser, title: "浏览器", icon: "safari")

                Spacer()
            }
            .padding(.horizontal, 34)
            .padding(.vertical, 15)
            .overlay(
                Rectangle()
                    .fill(Color.primary.opacity(0.06))
                    .frame(height: 0.75),
                alignment: .top
            )
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func openFeatureItem(_ feature: FeatureDescriptor) -> some View {
        let isHovered = hoveredFeatureID == feature.id
        let isReady = feature.stage == .ready
        let accent = featureTint(for: feature.id)

        return Button {
            if !viewModel.openFeature(id: feature.id) {
                activeFeatureSheet = feature
            }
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
                        .font(.system(size: 18, weight: .medium))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(isHovered || isReady ? accent : Color.primary.opacity(0.78))
                }
                .frame(width: 42, height: 42)

                VStack(alignment: .leading, spacing: 4) {
                    Text(feature.title)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(.primary)
                        .lineLimit(1)

                    Text(feature.subtitle)
                        .font(.system(size: 11.5))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                Image(systemName: "chevron.right")
                    .font(.system(size: 10.5, weight: .semibold))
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
                    .font(.system(size: 10.5, weight: .medium))
                Text(title)
                    .font(.system(size: 11, weight: .medium))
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

    private func featureTint(for id: String) -> Color {
        switch id {
        case "monitor": return .green
        case "large_file": return .blue
        case "duplicate_file": return .cyan
        case "similar_photo": return .purple
        case "uninstaller": return .red
        case "privacy": return .teal
        case "startup": return .orange
        case "space_analyze": return .indigo
        case "network_speed": return .green
        default: return .accentColor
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

// MARK: - Feature Detail Sheet (Clean macOS Guidance Drawer)

private struct FeatureDetailSheet: View {
    let feature: FeatureDescriptor
    let quickHealth: MacQuickHealth?
    let isMenuBarAgentRunning: Bool
    let onLaunchMenuBarAgent: () -> Void
    let onStartSmartScan: () -> Void
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.accentColor.opacity(0.12))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(Color.accentColor.opacity(0.24), lineWidth: 0.85)
                        )
                    Image(systemName: feature.iconName)
                        .font(.system(size: 22, weight: .medium))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(Color.accentColor)
                }
                .frame(width: 48, height: 48)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(feature.title)
                            .font(.system(size: 17, weight: .semibold, design: .rounded))
                        if feature.id == "monitor" {
                            ApplePillBadge(
                                text: isMenuBarAgentRunning ? "运行中" : "未启动",
                                tint: isMenuBarAgentRunning ? .green : .secondary
                            )
                        } else {
                            ApplePillBadge(
                                text: feature.stage == .ready ? "已就绪" : "即将推出",
                                tint: feature.stage == .ready ? .green : .secondary
                            )
                        }
                    }

                    Text(feature.subtitle)
                        .font(.system(size: 12.5))
                        .foregroundColor(.secondary)
                }

                Spacer()
            }

            Divider().opacity(0.5)

            if feature.id == "monitor", let health = quickHealth {
                VStack(alignment: .leading, spacing: 10) {
                    Text("顶部菜单栏实时监控")
                        .font(.system(size: 13, weight: .semibold))
                    Text(
                        isMenuBarAgentRunning
                            ? "顶部状态栏监控正在低内存驻留运行。点击屏幕右上角状态栏即可查看实时 CPU、内存压力、网速与隐私设备调用提醒。"
                            : "顶部状态栏监控当前未运行。启动后将在关闭主程序时继续以极低内存驻留，实时监测硬件指标与废纸篓残留。"
                    )
                    .font(.system(size: 12.5))
                    .foregroundColor(.secondary)
                    .lineSpacing(3)

                    HStack(spacing: 12) {
                        miniStatBox(title: "内存占用", value: "\(Int(health.memoryUsedPercent.rounded()))%", tint: .orange)
                        miniStatBox(title: "磁盘可用", value: ByteFormatter.formatBytes(health.diskAvailableBytes), tint: .blue)
                    }
                    .padding(.top, 4)
                }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text("功能说明")
                        .font(.system(size: 13, weight: .semibold))
                    Text(detailDescription(for: feature.id))
                        .font(.system(size: 12.5))
                        .foregroundColor(.secondary)
                        .lineSpacing(4)
                }
            }

            HStack {
                Button("关闭") {
                    onClose()
                }
                .font(.system(size: 12.5, weight: .medium))
                .buttonStyle(AppleSecondaryButtonStyle(horizontalPadding: 14, verticalPadding: 7))

                Spacer()

                if feature.id == "monitor" && !isMenuBarAgentRunning {
                    Button {
                        onLaunchMenuBarAgent()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "play.fill")
                                .font(.system(size: 11, weight: .semibold))
                            Text("启动状态栏监控")
                                .font(.system(size: 12.5, weight: .semibold))
                        }
                    }
                    .buttonStyle(ApplePrimaryButtonStyle(gradient: ApplePalette.mintGradient, horizontalPadding: 16, verticalPadding: 7))
                } else {
                    Button {
                        onStartSmartScan()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "sparkle.magnifyingglass")
                                .font(.system(size: 12, weight: .semibold))
                            Text("立即智能扫描")
                                .font(.system(size: 12.5, weight: .semibold))
                        }
                    }
                    .buttonStyle(ApplePrimaryButtonStyle(horizontalPadding: 16, verticalPadding: 7))
                }
            }
            .padding(.top, 4)
        }
        .padding(24)
        .frame(width: 410)
        .background(.regularMaterial)
    }

    private func miniStatBox(title: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 11))
                .foregroundColor(.secondary)
            Text(value)
                .font(.system(size: 16, weight: .bold, design: .rounded))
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

    private func detailDescription(for id: String) -> String {
        switch id {
        case "large_file":
            return "扫描下载目录与用户文件夹中超过阈值的大文件，支持分类筛选与安全移至废纸篓。"
        case "duplicate_file":
            return "通过文件体积、首尾抽样与 SHA-256 全量哈希三级比对，精准找出重复文件副本。"
        case "similar_photo":
            return "基于本地感知哈希分析连拍与相似照片，离线处理保护隐私，智能推荐最清晰照片。"
        case "uninstaller":
            return "移除不再使用的应用程序时，自动关联扫描偏好设置、支持文件与容器残留，彻底不留垃圾。"
        case "privacy":
            return "实时监测摄像头、麦克风与屏幕录制硬件状态，并在被调用时第一时间发出提醒。"
        case "startup":
            return "直观列出登录项与后台启动代理，帮助您禁用不必要的自启程序，加快 Mac 启动速度。"
        case "space_analyze":
            return "以层级视图展示磁盘各目录空间占比，逐层钻取定位最占空间的大目录。"
        default:
            return "可使用「开始扫描」对系统缓存、应用日志与浏览器数据进行全面空间体检。"
        }
    }
}
