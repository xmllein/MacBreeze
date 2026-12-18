import AppKit
import CoreKit
import SwiftUI

/// Reusable Apple macOS HIG design tokens and micro-components.
enum ApplePalette {
    static let primaryGradient = LinearGradient(
        colors: [Color(red: 0.04, green: 0.52, blue: 1.0), Color(red: 0.22, green: 0.68, blue: 1.0)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let mintGradient = LinearGradient(
        colors: [Color(red: 0.14, green: 0.78, blue: 0.55), Color(red: 0.08, green: 0.66, blue: 0.50)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static func gradient(for featureID: String) -> LinearGradient {
        let colors: [Color]
        switch featureID {
        case "monitor":
            colors = [Color(red: 0.16, green: 0.80, blue: 0.58), Color(red: 0.07, green: 0.63, blue: 0.48)]
        case "large_file":
            colors = [Color(red: 0.20, green: 0.55, blue: 1.0), Color(red: 0.12, green: 0.39, blue: 0.90)]
        case "uninstaller":
            colors = [Color(red: 1.0, green: 0.42, blue: 0.35), Color(red: 0.88, green: 0.24, blue: 0.24)]
        case "startup":
            colors = [Color(red: 1.0, green: 0.65, blue: 0.18), Color(red: 0.92, green: 0.47, blue: 0.10)]
        case "space_analyze":
            colors = [Color(red: 0.36, green: 0.42, blue: 0.96), Color(red: 0.25, green: 0.29, blue: 0.82)]
        case "duplicate_file":
            colors = [Color(red: 0.18, green: 0.72, blue: 0.88), Color(red: 0.10, green: 0.54, blue: 0.76)]
        case "similar_photo":
            colors = [Color(red: 0.72, green: 0.42, blue: 0.96), Color(red: 0.54, green: 0.26, blue: 0.84)]
        case "privacy":
            colors = [Color(red: 0.35, green: 0.76, blue: 0.44), Color(red: 0.20, green: 0.60, blue: 0.32)]
        case "network_speed":
            colors = [Color(red: 0.14, green: 0.78, blue: 0.55), Color(red: 0.08, green: 0.62, blue: 0.46)]
        default:
            colors = [.blue, .indigo]
        }
        return LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    static func healthColor(for level: MacHealthLevel) -> Color {
        switch level {
        case .optimal: return .green
        case .attention: return .orange
        case .warning: return .red
        }
    }
}

/// System-Settings-style rounded squircle icon badge.
struct AppleSquircleIcon: View {
    let systemName: String
    let gradient: LinearGradient
    var size: CGFloat = 34
    var iconSize: CGFloat = 16

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
                .fill(gradient)
                .frame(width: size, height: size)
                .shadow(color: .black.opacity(0.14), radius: 3, x: 0, y: 1.5)
            Image(systemName: systemName)
                .font(.system(size: iconSize, weight: .semibold))
                .foregroundColor(.white)
        }
    }
}

/// Soft pill status badge used across cards and scan results.
struct ApplePillBadge: View {
    let text: String
    let tint: Color

    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold))
            .foregroundColor(tint)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(
                Capsule(style: .continuous)
                    .fill(tint.opacity(0.14))
            )
    }
}

/// 3-step guided workflow indicator shown at the top of scan & completion screens.
struct GuidedStepHeader: View {
    let currentStep: Int // 1 = scanning, 2 = review, 3 = done

    private let steps: [(Int, String)] = [
        (1, "智能扫描"),
        (2, "确认清理项"),
        (3, "释放完成"),
    ]

    var body: some View {
        HStack(spacing: 8) {
            ForEach(steps, id: \.0) { step, title in
                HStack(spacing: 6) {
                    ZStack {
                        Circle()
                            .fill(stepBackground(for: step))
                            .frame(width: 20, height: 20)
                        if step < currentStep {
                            Image(systemName: "checkmark")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundColor(.white)
                        } else {
                            Text("\(step)")
                                .font(.system(size: 11, weight: .semibold, design: .rounded))
                                .foregroundColor(step == currentStep ? .white : .secondary)
                        }
                    }

                    Text(title)
                        .font(.system(size: 12, weight: step == currentStep ? .semibold : .regular))
                        .foregroundColor(step <= currentStep ? .primary : .secondary)
                }

                if step < steps.count {
                    Rectangle()
                        .fill(step < currentStep ? Color.accentColor.opacity(0.55) : Color.primary.opacity(0.1))
                        .frame(width: 28, height: 1.5)
                        .cornerRadius(1)
                }
            }
        }
    }

    private func stepBackground(for step: Int) -> Color {
        if step < currentStep {
            return .green
        } else if step == currentStep {
            return .accentColor
        } else {
            return Color.primary.opacity(0.08)
        }
    }
}

/// Tactile Apple-style primary capsule button with hover & press feedback.
struct ApplePrimaryButtonStyle: ButtonStyle {
    var gradient: LinearGradient = ApplePalette.primaryGradient
    var isDisabled: Bool = false
    var horizontalPadding: CGFloat = 0
    var verticalPadding: CGFloat = 0

    func makeBody(configuration: Configuration) -> some View {
        PrimaryButtonBody(
            configuration: configuration,
            gradient: gradient,
            isDisabled: isDisabled,
            horizontalPadding: horizontalPadding,
            verticalPadding: verticalPadding
        )
    }

    private struct PrimaryButtonBody: View {
        let configuration: Configuration
        let gradient: LinearGradient
        let isDisabled: Bool
        let horizontalPadding: CGFloat
        let verticalPadding: CGFloat
        @State private var isHovered = false

        var body: some View {
            configuration.label
                .padding(.horizontal, horizontalPadding)
                .padding(.vertical, verticalPadding)
                .foregroundColor(.white)
                .background(
                    Capsule(style: .continuous)
                        .fill(isDisabled ? LinearGradient(colors: [Color.secondary.opacity(0.35)], startPoint: .top, endPoint: .bottom) : gradient)
                )
                .brightness(!isDisabled && isHovered && !configuration.isPressed ? 0.05 : 0)
                .shadow(
                    color: isDisabled ? .clear : Color.accentColor.opacity(configuration.isPressed ? 0.15 : (isHovered ? 0.36 : 0.28)),
                    radius: configuration.isPressed ? 4 : (isHovered ? 12 : 10),
                    x: 0,
                    y: configuration.isPressed ? 2 : 5
                )
                .scaleEffect(configuration.isPressed ? 0.975 : 1.0)
                .animation(.spring(response: 0.22, dampingFraction: 0.78), value: configuration.isPressed)
                .animation(.easeOut(duration: 0.14), value: isHovered)
                .onHover { hovering in
                    isHovered = hovering
                }
        }
    }
}

/// Subtle translucent secondary button with hover & press feedback.
struct AppleSecondaryButtonStyle: ButtonStyle {
    var horizontalPadding: CGFloat = 0
    var verticalPadding: CGFloat = 0

    func makeBody(configuration: Configuration) -> some View {
        SecondaryButtonBody(
            configuration: configuration,
            horizontalPadding: horizontalPadding,
            verticalPadding: verticalPadding
        )
    }

    private struct SecondaryButtonBody: View {
        let configuration: Configuration
        let horizontalPadding: CGFloat
        let verticalPadding: CGFloat
        @State private var isHovered = false

        var body: some View {
            configuration.label
                .padding(.horizontal, horizontalPadding)
                .padding(.vertical, verticalPadding)
                .foregroundColor(.primary)
                .background(
                    Capsule(style: .continuous)
                        .fill(
                            Color.primary.opacity(
                                configuration.isPressed ? 0.14 : (isHovered ? 0.105 : 0.068)
                            )
                        )
                )
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(
                            Color.primary.opacity(isHovered ? 0.15 : 0.10),
                            lineWidth: 0.8
                        )
                )
                .scaleEffect(configuration.isPressed ? 0.98 : 1.0)
                .animation(.easeOut(duration: 0.14), value: configuration.isPressed)
                .animation(.easeOut(duration: 0.12), value: isHovered)
                .onHover { hovering in
                    isHovered = hovering
                }
        }
    }
}

/// Unified top header shared across all MainApp feature modules so traffic lights clearance,
/// back navigation, typography, and background material stay consistent.
struct ModuleHeaderView<Trailing: View>: View {
    @Environment(\.isSidebarVisible) private var isSidebarVisible
    @Environment(\.toggleSidebarAction) private var toggleSidebarAction

    let title: String
    let subtitle: String
    let onBack: () -> Void
    @ViewBuilder let trailing: () -> Trailing

    init(
        title: String,
        subtitle: String,
        onBack: @escaping () -> Void,
        @ViewBuilder trailing: @escaping () -> Trailing
    ) {
        self.title = title
        self.subtitle = subtitle
        self.onBack = onBack
        self.trailing = trailing
    }

    var body: some View {
        HStack(spacing: 10) {
            if !isSidebarVisible {
                Spacer().frame(width: 64)
            }

            if let toggleSidebar = toggleSidebarAction {
                Button {
                    toggleSidebar()
                } label: {
                    Image(systemName: "sidebar.left")
                        .font(.system(size: 12, weight: .medium))
                        .frame(width: 26, height: 24)
                }
                .buttonStyle(AppleSecondaryButtonStyle())
                .help(isSidebarVisible ? "收起侧边栏" : "展开侧边栏")
                .accessibilityLabel(isSidebarVisible ? "收起侧边栏" : "展开侧边栏")
            }

            if !isSidebarVisible {
                Button {
                    onBack()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 11.5, weight: .semibold))
                        Text("返回")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                }
                .buttonStyle(AppleSecondaryButtonStyle())
                .accessibilityLabel("返回首页")
            }

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundColor(.primary)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            trailing()
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(Color(nsColor: .underPageBackgroundColor).opacity(0.6))
    }
}

extension ModuleHeaderView where Trailing == EmptyView {
    init(title: String, subtitle: String, onBack: @escaping () -> Void) {
        self.init(title: title, subtitle: subtitle, onBack: onBack) {
            EmptyView()
        }
    }
}

/// The one selection control for list rows across the app: a native checkbox where checked
/// always means "this item will be removed". Photo tiles use `PhotoSelectionBadge` instead.
struct RemovalCheckbox: View {
    let isSelected: Bool
    var isDisabled: Bool = false
    let onToggle: () -> Void

    var body: some View {
        Toggle("", isOn: Binding(
            get: { isSelected },
            set: { _ in onToggle() }
        ))
        .labelsHidden()
        .toggleStyle(.checkbox)
        .disabled(isDisabled)
        .accessibilityLabel(isSelected ? "已选中，将被移除" : "未选中，将保留")
    }
}

/// Check badge drawn over a photo thumbnail; same meaning and color as `RemovalCheckbox`.
struct PhotoSelectionBadge: View {
    let isSelected: Bool

    var body: some View {
        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
            .font(.system(size: 16, weight: .semibold))
            .symbolRenderingMode(isSelected ? .palette : .monochrome)
            .foregroundStyle(Color.white, Color.accentColor)
            .shadow(color: .black.opacity(0.45), radius: 2)
            .accessibilityLabel(isSelected ? "已选中，将被移除" : "未选中，将保留")
    }
}

/// Shown in place of results after the user stops a scan, so a stopped scan never looks
/// like one that found nothing.
struct ScanCancelledView: View {
    var message: String = "扫描在中途停止，结果不完整，所以没有显示。"
    let onRescan: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "stop.circle")
                .font(.system(size: 32))
                .foregroundColor(.secondary)
            Text("扫描已取消")
                .font(.system(size: 13.5, weight: .semibold))
            Text(message)
                .font(.system(size: 12))
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
            Button("重新扫描", action: onRescan)
                .font(.system(size: 12.5, weight: .medium))
                .buttonStyle(AppleSecondaryButtonStyle(horizontalPadding: 16, verticalPadding: 7))
                .padding(.top, 4)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

enum StatusBannerKind {
    case success
    case info
    case warning
    case error

    var iconName: String {
        switch self {
        case .success: return "checkmark.circle.fill"
        case .info: return "info.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .error: return "xmark.octagon.fill"
        }
    }

    var tint: Color {
        switch self {
        case .success: return .green
        case .info: return .accentColor
        case .warning: return .orange
        case .error: return .red
        }
    }
}

/// Dismissible status banner with optional auto-dismiss timer.
struct InlineStatusBanner: View {
    let message: String
    var kind: StatusBannerKind = .success
    var autoDismissSeconds: Double? = 4.5
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: kind.iconName)
                .font(.system(size: 13))
                .foregroundColor(kind.tint)
            Text(message)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(.primary)
                .lineLimit(2)
            Spacer(minLength: 8)
            Button {
                onDismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(.secondary)
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭提示")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(kind.tint.opacity(0.10))
        .overlay(
            Rectangle()
                .fill(kind.tint.opacity(0.20))
                .frame(height: 0.75),
            alignment: .bottom
        )
        .task(id: message) {
            guard let delay = autoDismissSeconds, delay > 0 else { return }
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            if !Task.isCancelled {
                onDismiss()
            }
        }
    }
}

/// Memory-bounded, downsampled app icon cache to avoid decoding full 1024px multi-rep
/// NSWorkspace icons synchronously during SwiftUI scrolling.
@MainActor
final class DownsampledAppIconCache {
    static let shared = DownsampledAppIconCache()

    private var cache: [String: NSImage] = [:]
    private let maxEntries = 160

    func icon(forFile path: String, pointSize: CGFloat = 28) -> NSImage {
        let key = "\(path)#\(Int(pointSize))"
        if let existing = cache[key] {
            return existing
        }
        let downsampled: NSImage = autoreleasepool {
            let raw = NSWorkspace.shared.icon(forFile: path)
            return Self.downsample(raw, pointSize: pointSize, scale: 2)
        }
        if cache.count >= maxEntries {
            cache.removeAll(keepingCapacity: true)
        }
        cache[key] = downsampled
        return downsampled
    }

    func clear() {
        cache.removeAll(keepingCapacity: false)
    }

    private static func downsample(_ image: NSImage, pointSize: CGFloat, scale: CGFloat) -> NSImage {
        let pixelSize = Int(pointSize * scale)
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil,
                  width: pixelSize,
                  height: pixelSize,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              )
        else {
            let copy = image.copy() as? NSImage ?? image
            copy.size = NSSize(width: pointSize, height: pointSize)
            return copy
        }
        ctx.interpolationQuality = .high
        let targetRect = CGRect(x: 0, y: 0, width: pixelSize, height: pixelSize)
        var proposed = NSRect(x: 0, y: 0, width: pointSize, height: pointSize)
        if let cg = image.cgImage(forProposedRect: &proposed, context: nil, hints: nil) {
            ctx.draw(cg, in: targetRect)
        } else {
            let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: false)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = nsCtx
            image.draw(in: targetRect, from: .zero, operation: .copy, fraction: 1.0)
            NSGraphicsContext.restoreGraphicsState()
        }
        guard let smallCG = ctx.makeImage() else {
            return image
        }
        return NSImage(cgImage: smallCG, size: NSSize(width: pointSize, height: pointSize))
    }
}

/// Native macOS System Settings -> Storage style segmented capacity bar.
struct MacOSStorageBar: View {
    let usedFraction: Double
    let accentColor: Color

    @State private var animatedFraction: Double = 0

    var body: some View {
        let clamped = min(1.0, max(0.04, animatedFraction))
        let systemPart = clamped * 0.28
        let appPart = clamped * 0.44
        let cachePart = clamped * 0.28

        GeometryReader { geo in
            let w = geo.size.width
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(Color.primary.opacity(0.08))

                HStack(spacing: 1.5) {
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(Color.blue.opacity(0.9))
                        .frame(width: max(4, w * appPart))
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(accentColor.opacity(0.9))
                        .frame(width: max(4, w * cachePart))
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(Color.purple.opacity(0.8))
                        .frame(width: max(4, w * systemPart))
                }
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            }
        }
        .frame(height: 8)
        .onAppear {
            withAnimation(.spring(response: 0.75, dampingFraction: 0.82)) {
                animatedFraction = usedFraction
            }
        }
        .onChange(of: usedFraction) { newVal in
            withAnimation(.spring(response: 0.6, dampingFraction: 0.85)) {
                animatedFraction = newVal
            }
        }
    }
}

/// Subtle drifting macOS ambient aurora glow that makes hero views feel alive.
struct AmbientMacAura: View {
    let primary: Color
    let secondary: Color
    var size: CGFloat = 152

    @State private var drift = false

    var body: some View {
        ZStack {
            Circle()
                .fill(primary.opacity(0.24))
                .frame(width: size * 0.78, height: size * 0.78)
                .blur(radius: 24)
                .offset(x: drift ? 10 : -10, y: drift ? -8 : 8)

            Circle()
                .fill(secondary.opacity(0.20))
                .frame(width: size * 0.72, height: size * 0.72)
                .blur(radius: 26)
                .offset(x: drift ? -12 : 12, y: drift ? 10 : -10)
        }
        .frame(width: size, height: size)
        .onAppear {
            withAnimation(.easeInOut(duration: 4.2).repeatForever(autoreverses: true)) {
                drift = true
            }
        }
    }
}

/// Alive radar ripple orb used during active scanning.
struct LivelyScanRadarOrb: View {
    let isScanning: Bool
    let isClean: Bool

    @State private var ripple = false
    @State private var spinAngle: Double = 0

    var body: some View {
        ZStack {
            if isScanning {
                Circle()
                    .stroke(Color.accentColor.opacity(ripple ? 0.0 : 0.35), lineWidth: 2)
                    .frame(width: ripple ? 76 : 48, height: ripple ? 76 : 48)
                    .animation(.easeOut(duration: 1.4).repeatForever(autoreverses: false), value: ripple)

                Circle()
                    .fill(Color.accentColor.opacity(0.10))
                    .frame(width: 54, height: 54)

                Circle()
                    .trim(from: 0, to: 0.68)
                    .stroke(ApplePalette.primaryGradient, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .frame(width: 54, height: 54)
                    .rotationEffect(.degrees(spinAngle))

                Image(systemName: "sparkle.magnifyingglass")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(ApplePalette.primaryGradient)
            } else {
                Circle()
                    .fill((isClean ? Color.green : Color.accentColor).opacity(0.12))
                    .frame(width: 54, height: 54)

                Image(systemName: isClean ? "checkmark.circle.fill" : "sparkles")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(isClean ? ApplePalette.mintGradient : ApplePalette.primaryGradient)
            }
        }
        .frame(width: 60, height: 60)
        .onAppear {
            if isScanning {
                startAnimations()
            }
        }
        .onChange(of: isScanning) { active in
            if active {
                startAnimations()
            } else {
                ripple = false
                spinAngle = 0
            }
        }
    }

    private func startAnimations() {
        ripple = true
        spinAngle = 0
        withAnimation(.linear(duration: 1.05).repeatForever(autoreverses: false)) {
            spinAngle = 360
        }
    }
}

/// Native macOS Control Center / Activity Monitor circular progress ring.
struct CircularMetricRing: View {
    let progress: Double
    let tint: Color
    var lineWidth: CGFloat = 5

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.primary.opacity(0.08), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: min(1.0, max(0.02, progress)))
                .stroke(
                    tint,
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .animation(.spring(response: 0.55, dampingFraction: 0.82), value: progress)
        }
    }
}
