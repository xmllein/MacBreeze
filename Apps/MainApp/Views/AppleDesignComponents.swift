import AppKit
import CoreKit
import DesignKit
import SwiftUI

/// Reusable Apple macOS HIG design tokens and micro-components.
enum ApplePalette {
    /// Follows the accent color chosen in System Settings → Appearance.
    static let primaryGradient = LinearGradient(
        colors: [Color.accentColor, Color.accentColor.opacity(0.8)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let mintGradient = LinearGradient(
        colors: [Color(red: 0.14, green: 0.78, blue: 0.55), Color(red: 0.08, green: 0.66, blue: 0.50)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    /// The one color of each tool, used by the sidebar, the home grid and the tool's icons.
    static func tint(for featureID: String) -> Color {
        switch featureID {
        case "monitor": return .mint
        case "large_file": return .blue
        case "duplicate_file": return .cyan
        case "similar_photo": return .purple
        case "space_analyze": return .indigo
        case "uninstaller": return .red
        case "startup": return .orange
        case "privacy": return .teal
        case "network_speed": return .green
        case "hardware": return .gray
        default: return .accentColor
        }
    }

    static func gradient(for featureID: String) -> LinearGradient {
        let color = Self.tint(for: featureID)
        return LinearGradient(colors: [color, color.opacity(0.78)], startPoint: .topLeading, endPoint: .bottomTrailing)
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
            .font(.app(.caption2, weight: .semibold))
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
        (1, String(localized: "智能扫描")),
        (2, String(localized: "确认清理项")),
        (3, String(localized: "释放完成")),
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
                                .font(.app(.caption2, weight: .bold))
                                .foregroundColor(.white)
                        } else {
                            Text("\(step)")
                                .font(.app(.caption, weight: .semibold, design: .rounded))
                                .foregroundColor(step == currentStep ? .white : .secondary)
                        }
                    }

                    Text(title)
                        .font(.app(.body, weight: step == currentStep ? .semibold : .regular))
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
            isDisabledFlag: isDisabled,
            horizontalPadding: horizontalPadding,
            verticalPadding: verticalPadding
        )
    }

    private struct PrimaryButtonBody: View {
        let configuration: Configuration
        let gradient: LinearGradient
        let isDisabledFlag: Bool
        let horizontalPadding: CGFloat
        let verticalPadding: CGFloat
        @Environment(\.isEnabled) private var isEnabled
        @State private var isHovered = false

        /// `.disabled(...)` on the button is enough; `isDisabled` stays for callers that pass it.
        private var isDisabled: Bool {
            isDisabledFlag || !isEnabled
        }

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
                    // Neutral, so it suits the mint and accent gradients alike.
                    color: isDisabled ? .clear : Color.black.opacity(configuration.isPressed ? 0.10 : (isHovered ? 0.22 : 0.16)),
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
        @Environment(\.isEnabled) private var isEnabled
        @State private var isHovered = false

        var body: some View {
            configuration.label
                .padding(.horizontal, horizontalPadding)
                .padding(.vertical, verticalPadding)
                .foregroundColor(isEnabled ? .primary : .secondary)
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
                .opacity(isEnabled ? 1 : 0.55)
                .scaleEffect(configuration.isPressed ? 0.98 : 1.0)
                .animation(.easeOut(duration: 0.14), value: configuration.isPressed)
                .animation(.easeOut(duration: 0.12), value: isHovered)
                .onHover { hovering in
                    isHovered = hovering
                }
        }
    }
}

/// Top bar of every page in the main window: sidebar toggle, back button, title and the
/// page's own controls on the right. When the sidebar is hidden it leaves room for the
/// window's traffic-light buttons.
struct ModuleHeaderView<Trailing: View>: View {
    @Environment(\.isSidebarVisible) private var isSidebarVisible
    @Environment(\.toggleSidebarAction) private var toggleSidebarAction
    @Environment(\.goBackAction) private var goBackAction

    let title: String
    let subtitle: String
    @ViewBuilder let trailing: () -> Trailing

    init(
        title: String,
        subtitle: String,
        @ViewBuilder trailing: @escaping () -> Trailing
    ) {
        self.title = title
        self.subtitle = subtitle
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
                        .font(.app(.body, weight: .medium))
                        .frame(width: 26, height: 24)
                }
                .buttonStyle(AppleSecondaryButtonStyle())
                .help(isSidebarVisible ? "隐藏边栏 (⌃⌘S)" : "显示边栏 (⌃⌘S)")
                .accessibilityLabel(isSidebarVisible ? "隐藏边栏" : "显示边栏")
            }

            Button {
                goBackAction?()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.app(.body, weight: .semibold))
                    .frame(width: 26, height: 24)
            }
            .buttonStyle(AppleSecondaryButtonStyle())
            .disabled(goBackAction == nil)
            .help("返回上一页 (⌘[)")
            .accessibilityLabel("返回上一页")

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.app(.headline, weight: .semibold))
                    .foregroundColor(.primary)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.app(.caption))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }
            .padding(.leading, 2)

            Spacer(minLength: 8)

            trailing()
        }
        .frame(minHeight: 52)
        .padding(.horizontal, 18)
        .padding(.vertical, 6)
        .background(Color(nsColor: .underPageBackgroundColor).opacity(0.6))
    }
}

extension ModuleHeaderView where Trailing == EmptyView {
    init(title: String, subtitle: String) {
        self.init(title: title, subtitle: subtitle) {
            EmptyView()
        }
    }
}

/// The one selection control for list rows across the app: a native checkbox where checked
/// always means "this item will be removed". Photo tiles use `PhotoSelectionBadge` instead.
struct RemovalCheckbox: View {
    /// The row's item (file, app, folder) as VoiceOver names the checkbox; the row draws it.
    let name: String
    let isSelected: Bool
    var isDisabled: Bool = false
    let onToggle: () -> Void

    var body: some View {
        Toggle(name, isOn: Binding(
            get: { isSelected },
            set: { _ in onToggle() }
        ))
        .labelsHidden()
        .toggleStyle(.checkbox)
        .disabled(isDisabled)
        // VoiceOver reads "<name>, 已选中，将被移除" instead of the state alone, which did not
        // say which row it was.
        .accessibilityValue(isSelected ? Text("已选中，将被移除") : Text("未选中，将保留"))
    }
}

/// Check badge drawn over a photo thumbnail; same meaning and color as `RemovalCheckbox`.
struct PhotoSelectionBadge: View {
    let isSelected: Bool

    var body: some View {
        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
            .font(.app(.headline, weight: .semibold))
            .symbolRenderingMode(isSelected ? .palette : .monochrome)
            .foregroundStyle(Color.white, Color.accentColor)
            .shadow(color: .black.opacity(0.45), radius: 2)
            .accessibilityLabel(isSelected ? "已选中，将被移除" : "未选中，将保留")
    }
}

/// Shown in place of results after the user stops a scan, so a stopped scan never looks
/// like one that found nothing.
struct ScanCancelledView: View {
    var message: String = String(localized: "扫描在中途停止，结果不完整，所以没有显示。")
    let onRescan: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "stop.circle")
                .font(.system(size: 32))
                .foregroundColor(.secondary)
            Text("扫描已取消")
                .font(.app(.callout, weight: .semibold))
            Text(message)
                .font(.app(.body))
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
            Button("重新扫描", action: onRescan)
                .font(.app(.body, weight: .medium))
                .buttonStyle(AppleSecondaryButtonStyle(horizontalPadding: 16, verticalPadding: 7))
                .padding(.top, 4)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Shown before a tool's first scan. Opening a tool never starts a scan on its own: scanning
/// the Desktop, Documents, Downloads or Pictures folders makes macOS ask for access, so the
/// user should see which folders will be read and why before any prompt appears.
struct ScanStartView: View {
    let icon: String
    let title: String
    let detail: String
    /// Folders the scan reads, as shown to the user (for example "下载", "文稿").
    let folders: [String]
    var startTitle: String = String(localized: "开始扫描")
    let onStart: () -> Void
    var onChooseFolder: (() -> Void)?

    var body: some View {
        GeometryReader { geo in
            ScrollView(.vertical, showsIndicators: false) {
                content
                    .padding(28)
                    .frame(maxWidth: .infinity, minHeight: geo.size.height)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var content: some View {
        VStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 34, weight: .regular))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(Color.accentColor)

            Text(title)
                .font(.app(.headline, weight: .semibold))

            Text(detail)
                .font(.app(.body))
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 440)

            if !folders.isEmpty {
                VStack(spacing: 8) {
                    Text("将读取这些位置")
                        .font(.app(.caption, weight: .medium))
                        .foregroundColor(.secondary)
                    HStack(spacing: 6) {
                        ForEach(folders, id: \.self) { folder in
                            HStack(spacing: 4) {
                                Image(systemName: "folder")
                                    .font(.app(.caption2))
                                Text(folder)
                                    .font(.app(.caption, weight: .medium))
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(Color.primary.opacity(0.06)))
                        }
                    }
                }
                .padding(.top, 2)
            }

            Text("macOS 可能会询问是否允许 MacBreeze 访问这些文件夹；不允许的位置会被跳过。扫描只读取文件信息，不会改动文件，删除前都会先请你确认。")
                .font(.app(.caption))
                .foregroundColor(.secondary.opacity(0.9))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 440)

            HStack(spacing: 10) {
                if let onChooseFolder {
                    Button("选择其他文件夹…", action: onChooseFolder)
                        .font(.app(.body, weight: .medium))
                        .buttonStyle(AppleSecondaryButtonStyle(horizontalPadding: 14, verticalPadding: 7))
                }
                Button(action: onStart) {
                    Text(startTitle)
                        .font(.app(.body, weight: .semibold))
                }
                .buttonStyle(ApplePrimaryButtonStyle(horizontalPadding: 18, verticalPadding: 7))
                .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 6)
        }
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

/// A button shown at the trailing end of an `InlineStatusBanner`, such as *撤销*.
struct BannerAction: Identifiable {
    let title: String
    let action: () -> Void

    var id: String { title }
}

/// Dismissible status banner with optional auto-dismiss timer.
struct InlineStatusBanner: View {
    let message: String
    var kind: StatusBannerKind = .success
    /// Only success and info banners go away on their own; warnings and errors stay until closed.
    /// A banner with actions stays until closed too, so its *撤销* button does not vanish
    /// before the user gets to it.
    var autoDismissSeconds: Double? = 8
    var actions: [BannerAction] = []
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: kind.iconName)
                .font(.app(.callout))
                .foregroundColor(kind.tint)
            Text(message)
                .font(.app(.body, weight: .medium))
                .foregroundColor(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            Spacer(minLength: 8)
            ForEach(actions) { item in
                Button(item.title, action: item.action)
                    .font(.app(.caption, weight: .medium))
                    .buttonStyle(AppleSecondaryButtonStyle(horizontalPadding: 10, verticalPadding: 4))
                    .fixedSize()
            }
            Button {
                onDismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.app(.caption2, weight: .semibold))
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
            guard kind == .success || kind == .info, actions.isEmpty else { return }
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
            // Read the icon the bundle ships first. `NSWorkspace.icon(forFile:)` hands back an
            // IconServices image that can still be the generic app placeholder the first time
            // it is drawn; snapshotting that into the cache below would keep the placeholder
            // for good, which is why every app showed the default icon.
            let raw = Self.bundleIcon(atPath: path) ?? NSWorkspace.shared.icon(forFile: path)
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

    /// The icon an `.app` bundle declares in its Info.plist: the `.icns` file named by
    /// `CFBundleIconFile`, else the asset-catalog image named by `CFBundleIconName`.
    /// Returns nil for anything else (a plain file, an iOS app wrapper), so the caller can
    /// fall back to NSWorkspace.
    static func bundleIcon(atPath path: String) -> NSImage? {
        guard path.hasSuffix(".app") else { return nil }
        let infoPlistPath = (path as NSString).appendingPathComponent("Contents/Info.plist")
        guard let data = FileManager.default.contents(atPath: infoPlistPath),
              let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any]
        else {
            return nil
        }

        let resources = (path as NSString).appendingPathComponent("Contents/Resources")
        if let iconFile = (plist["CFBundleIconFile"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !iconFile.isEmpty
        {
            let fileName = (iconFile as NSString).pathExtension.isEmpty ? iconFile + ".icns" : iconFile
            let iconPath = (resources as NSString).appendingPathComponent(fileName)
            if let image = NSImage(contentsOfFile: iconPath), image.isValid, !image.representations.isEmpty {
                return image
            }
        }

        if let iconName = (plist["CFBundleIconName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !iconName.isEmpty,
           let bundle = Bundle(path: path),
           let image = bundle.image(forResource: iconName),
           image.isValid
        {
            return image
        }

        return nil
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
                    .font(.app(.title, weight: .semibold))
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
