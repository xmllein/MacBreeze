import AppKit
import CoreKit
import DesignKit
import MonitorKit
import SwiftUI

@MainActor
final class HardwareInfoViewModel: ObservableObject {
    @Published private(set) var profile: HardwareProfile?
    @Published var bannerMessage: String?

    /// Reads the profile when the page opens. It takes a few milliseconds, so it runs on the
    /// main actor (the display list needs it anyway).
    func load() {
        profile = HardwareProfileReader.read()
    }

    /// Copies a plain-text summary, handy for a support request or a sale listing.
    func copySummary() {
        guard let profile else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(HardwareInfoText.summary(of: profile), forType: .string)
        bannerMessage = String(localized: "已拷贝硬件信息")
    }
}

/// Text for the hardware page, kept apart so the page and the copied summary say the same.
enum HardwareInfoText {
    static func cores(_ processor: HardwareProfile.Processor) -> String {
        if let performance = processor.performanceCores, let efficiency = processor.efficiencyCores {
            return String(localized: "\(processor.totalCores) 核（\(performance) 性能核 + \(efficiency) 能效核）")
        }
        return String(localized: "\(processor.totalCores) 核 · \(processor.threads) 线程")
    }

    static func resolution(_ display: HardwareProfile.Display) -> String {
        "\(display.pixelWidth) × \(display.pixelHeight)"
    }

    static func batteryCondition(_ battery: HardwareProfile.Battery) -> (text: String, isGood: Bool)? {
        guard let health = battery.healthPercent else { return nil }
        // macOS itself recommends service once capacity drops below about 80%.
        return health >= 80 ? (String(localized: "正常"), true) : (String(localized: "建议检查"), false)
    }

    static func powerState(_ battery: HardwareProfile.Battery) -> String {
        if battery.isCharging { return String(localized: "正在充电") }
        return battery.isOnACPower ? String(localized: "已接电源") : String(localized: "使用电池")
    }

    static func summary(of profile: HardwareProfile) -> String {
        var lines: [String] = []
        lines.append(String(localized: "\(profile.modelName)（\(profile.modelIdentifier)）"))
        if profile.systemBuild.isEmpty {
            lines.append(String(localized: "系统：\(profile.systemVersion)"))
        } else {
            lines.append(String(localized: "系统：\(profile.systemVersion)（\(profile.systemBuild)）"))
        }
        lines.append(String(localized: "处理器：\(profile.processor.name)，\(cores(profile.processor))"))
        for gpu in profile.graphics {
            if let gpuCores = gpu.coreCount {
                lines.append(String(localized: "图形：\(gpu.name)，\(gpuCores) 核"))
            } else {
                lines.append(String(localized: "图形：\(gpu.name)"))
            }
        }
        lines.append(String(localized: "内存：\(ByteFormatter.formatMemoryBytes(profile.memoryBytes))"))
        let total = ByteFormatter.formatBytes(profile.disk.totalBytes)
        let available = ByteFormatter.formatBytes(profile.disk.availableBytes)
        lines.append(String(localized: "启动磁盘：\(profile.disk.volumeName)，共 \(total)，可用 \(available)"))
        for display in profile.displays {
            lines.append(String(localized: "显示器：\(display.name)，\(resolution(display))"))
        }
        if let battery = profile.battery {
            var parts: [String] = []
            if let cycles = battery.cycleCount { parts.append(String(localized: "循环 \(cycles) 次")) }
            if let health = battery.healthPercent { parts.append(String(localized: "最大容量 \(health)%")) }
            let detail = parts.isEmpty ? String(localized: "无法读取") : parts.joined(separator: String(localized: "、"))
            lines.append(String(localized: "电池：\(detail)"))
        }
        return lines.joined(separator: "\n")
    }
}

/// What this Mac is made of: model, macOS, chip, graphics, memory, startup disk, displays and
/// battery health, read straight from the system.
struct HardwareInfoView: View {
    @ObservedObject var viewModel: HardwareInfoViewModel
    let onOpenFeature: (String) -> Void

    private let columns = [GridItem(.adaptive(minimum: 300), spacing: 14, alignment: .top)]

    var body: some View {
        VStack(spacing: 0) {
            ModuleHeaderView(
                title: String(localized: "硬件信息"),
                subtitle: String(localized: "这台 Mac 的型号、芯片、内存、磁盘和电池")
            ) {
                Button {
                    viewModel.copySummary()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "doc.on.doc").font(.app(.caption))
                        Text("拷贝信息").font(.app(.caption, weight: .medium))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                }
                .buttonStyle(AppleSecondaryButtonStyle())
                .disabled(viewModel.profile == nil)
                .help("把这些信息拷贝为文本")

                Button {
                    viewModel.load()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.app(.body, weight: .medium))
                        .padding(6)
                }
                .buttonStyle(AppleSecondaryButtonStyle())
                .help("重新读取")
                .accessibilityLabel("重新读取")
            }
            Divider().opacity(0.6)

            if let msg = viewModel.bannerMessage {
                InlineStatusBanner(
                    message: msg,
                    kind: .success,
                    autoDismissSeconds: 3,
                    onDismiss: { viewModel.bannerMessage = nil }
                )
            }

            if let profile = viewModel.profile {
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 16) {
                        heroCard(profile)
                        LazyVGrid(columns: columns, alignment: .leading, spacing: 14) {
                            processorCard(profile.processor)
                            graphicsCard(profile.graphics)
                            memoryCard(profile.memoryBytes)
                            diskCard(profile.disk)
                            displaysCard(profile.displays)
                            if let battery = profile.battery {
                                batteryCard(battery)
                            }
                        }
                    }
                    .padding(24)
                    .frame(maxWidth: 960)
                    .frame(maxWidth: .infinity)
                }
            } else {
                ProgressView("正在读取硬件信息…")
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            viewModel.load()
        }
    }

    // MARK: - Hero

    private func heroCard(_ profile: HardwareProfile) -> some View {
        HStack(spacing: 18) {
            Image(systemName: profile.battery == nil ? "desktopcomputer" : "laptopcomputer")
                .font(.system(size: 46, weight: .light))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(Color.accentColor)
                .frame(width: 72, height: 72)

            VStack(alignment: .leading, spacing: 6) {
                Text(profile.modelName)
                    .font(.app(.title, weight: .semibold))
                    .textSelection(.enabled)
                HStack(spacing: 6) {
                    Text(profile.systemVersion)
                    if !profile.systemBuild.isEmpty {
                        Text("（\(profile.systemBuild)）")
                    }
                }
                .font(.app(.body))
                .foregroundColor(.secondary)
                .textSelection(.enabled)
                ApplePillBadge(text: profile.modelIdentifier, tint: .secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(20)
        .background(cardBackground)
    }

    // MARK: - Cards

    private func processorCard(_ processor: HardwareProfile.Processor) -> some View {
        infoCard(title: String(localized: "处理器"), icon: "cpu") {
            infoRow("型号", processor.name)
            infoRow("核心", HardwareInfoText.cores(processor))
        }
    }

    private func graphicsCard(_ graphics: [HardwareProfile.Graphics]) -> some View {
        infoCard(title: String(localized: "图形"), icon: "cube.transparent") {
            if graphics.isEmpty {
                infoRow("型号", String(localized: "无法读取"))
            }
            ForEach(Array(graphics.enumerated()), id: \.offset) { _, gpu in
                infoRow("型号", gpu.name)
                if let cores = gpu.coreCount {
                    infoRow("核心", String(localized: "\(cores) 核"))
                }
            }
        }
    }

    private func memoryCard(_ bytes: UInt64) -> some View {
        infoCard(title: String(localized: "内存"), icon: "memorychip") {
            infoRow("容量", ByteFormatter.formatMemoryBytes(bytes))
        }
    }

    private func diskCard(_ disk: HardwareProfile.Disk) -> some View {
        let used = disk.totalBytes > disk.availableBytes ? disk.totalBytes - disk.availableBytes : 0
        let ratio = disk.totalBytes > 0 ? Double(used) / Double(disk.totalBytes) : 0
        return infoCard(title: String(localized: "启动磁盘"), icon: "internaldrive") {
            infoRow("名称", disk.volumeName)
            let available = ByteFormatter.formatBytes(disk.availableBytes)
            let total = ByteFormatter.formatBytes(disk.totalBytes)
            infoRow("可用", String(localized: "\(available)，共 \(total)"))
            meter(ratio: ratio, tint: ratio >= 0.85 ? .red : .accentColor)
            Button {
                onOpenFeature("space_analyze")
            } label: {
                HStack(spacing: 3) {
                    Text("查看空间都用在了哪里")
                    Image(systemName: "chevron.right").font(.app(.caption2, weight: .semibold))
                }
                .font(.app(.caption, weight: .medium))
                .foregroundColor(.accentColor)
            }
            .buttonStyle(.plain)
            .padding(.top, 2)
        }
    }

    private func displaysCard(_ displays: [HardwareProfile.Display]) -> some View {
        infoCard(
            title: displays.count > 1 ? String(localized: "显示器（\(displays.count) 台）") : String(localized: "显示器"),
            icon: "display"
        ) {
            if displays.isEmpty {
                infoRow("显示器", String(localized: "无法读取"))
            }
            ForEach(Array(displays.enumerated()), id: \.offset) { index, display in
                if index > 0 {
                    Divider().opacity(0.4)
                }
                HStack(spacing: 6) {
                    Text(display.name)
                        .font(.app(.body, weight: .medium))
                        .lineLimit(1)
                    if display.isMain && displays.count > 1 {
                        ApplePillBadge(text: String(localized: "主显示器"), tint: .accentColor)
                    }
                }
                infoRow("分辨率", HardwareInfoText.resolution(display))
                if display.pointWidth != display.pixelWidth {
                    infoRow("显示效果", String(localized: "看起来像 \(display.pointWidth) × \(display.pointHeight)"))
                }
            }
        }
    }

    private func batteryCard(_ battery: HardwareProfile.Battery) -> some View {
        infoCard(title: String(localized: "电池"), icon: battery.isCharging ? "battery.100.bolt" : "battery.75") {
            if let charge = battery.chargePercent {
                infoRow("电量", String(localized: "\(charge)% · \(HardwareInfoText.powerState(battery))"))
                meter(ratio: Double(charge) / 100, tint: charge <= 20 ? .orange : .green)
            }
            if let cycles = battery.cycleCount {
                infoRow("循环次数", String(localized: "\(cycles) 次"))
            }
            if let health = battery.healthPercent, let condition = HardwareInfoText.batteryCondition(battery) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("最大容量")
                        .font(.app(.caption))
                        .foregroundColor(.secondary)
                        .frame(width: 64, alignment: .leading)
                    Text("\(health)%")
                        .font(.app(.body, weight: .medium))
                        .monospacedDigit()
                    ApplePillBadge(text: condition.text, tint: condition.isGood ? .green : .orange)
                    Spacer(minLength: 0)
                }
                .help("充满时的容量与出厂设计容量之比。低于 80% 时 macOS 通常会建议维修电池。")
            }
        }
    }

    // MARK: - Building blocks

    private func infoCard<Content: View>(
        title: String,
        icon: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label {
                Text(title).font(.app(.callout, weight: .semibold))
            } icon: {
                Image(systemName: icon)
                    .font(.app(.callout, weight: .medium))
                    .foregroundColor(.accentColor)
            }
            VStack(alignment: .leading, spacing: 7) {
                content()
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground)
    }

    private func infoRow(_ label: LocalizedStringKey, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label)
                .font(.app(.caption))
                .foregroundColor(.secondary)
                .frame(width: 64, alignment: .leading)
            Text(value)
                .font(.app(.body))
                .monospacedDigit()
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }

    private func meter(ratio: Double, tint: Color) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule(style: .continuous).fill(Color.primary.opacity(0.08))
                Capsule(style: .continuous)
                    .fill(tint)
                    .frame(width: max(4, geo.size.width * min(1, max(0, ratio))))
            }
        }
        .frame(height: 5)
    }

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(Color(nsColor: .controlBackgroundColor).opacity(0.7))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.8)
            )
    }
}
