import AppKit
import CoreKit
import DesignKit
import NetworkSpeedKit
import SwiftUI

@MainActor
final class NetworkSpeedTestViewModel: ObservableObject {
    @Published var progress: SpeedTestProgress = SpeedTestProgress()
    @Published var history: [SpeedTestRecord] = SpeedTestHistoryStore.load()
    @Published var bannerMessage: String?

    private let engine = NetworkSpeedEngine()
    private var testTask: Task<Void, Never>?

    var isRunning: Bool {
        progress.phase.isRunning
    }

    func startTest() {
        testTask?.cancel()
        progress = SpeedTestProgress(phase: .pinging, progressFraction: 0.03)
        bannerMessage = nil

        testTask = Task {
            for await update in engine.runSpeedTest() {
                if Task.isCancelled { break }
                self.progress = update
                if update.phase == .completed, let record = SpeedTestRecord.from(progress: update) {
                    self.history = SpeedTestHistoryStore.append(record)
                }
            }
        }
    }

    func cancelTest() {
        testTask?.cancel()
        testTask = nil
        if progress.phase.isRunning {
            progress = SpeedTestProgress(phase: .idle)
        }
    }

    func copyLatestResult() {
        guard progress.phase == .completed,
              let dl = progress.downloadMbps,
              let ul = progress.uploadMbps
        else { return }
        let pingText = progress.pingMs.map { String(format: "%.0f ms", $0) } ?? "--"
        let jitterText = progress.jitterMs.map { String(format: "%.1f ms", $0) } ?? "--"
        let gradeText = progress.qualityGrade?.title ?? ""
        let summary = String(localized: "MacBreeze 网络测速结果（\(gradeText)）\n下载：\(SpeedTestProgress.formatMbps(dl)) (\(SpeedTestProgress.formatMBPerSec(fromMbps: dl)))\n上传：\(SpeedTestProgress.formatMbps(ul)) (\(SpeedTestProgress.formatMBPerSec(fromMbps: ul)))\n延迟：\(pingText) · 抖动：\(jitterText)\n节点：\(progress.serverName)")
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(summary, forType: .string)
        bannerMessage = String(localized: "测速结果已复制到剪贴板")
    }

    func clearHistory() {
        SpeedTestHistoryStore.clear()
        history = []
    }
}

struct NetworkSpeedTestView: View {
    @ObservedObject var viewModel: NetworkSpeedTestViewModel

    private static let historyDateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.setLocalizedDateFormatFromTemplate("MMddjjmm")
        return df
    }()

    var body: some View {
        VStack(spacing: 0) {
            topHeader
            Divider().opacity(0.6)

            if let msg = viewModel.bannerMessage {
                InlineStatusBanner(
                    message: msg,
                    kind: .success,
                    autoDismissSeconds: 3.0,
                    onDismiss: { viewModel.bannerMessage = nil }
                )
            }

            ScrollView(.vertical, showsIndicators: true) {
                VStack(spacing: 16) {
                    // Top Gauge + Action Area
                    HStack(spacing: 26) {
                        speedometerGauge
                            .frame(width: 232, height: 204)

                        VStack(alignment: .leading, spacing: 11) {
                            HStack(spacing: 8) {
                                Text(viewModel.progress.phase.title)
                                    .font(.app(.title, weight: .semibold, design: .rounded))
                                if let grade = viewModel.progress.qualityGrade, viewModel.progress.phase == .completed {
                                    ApplePillBadge(text: grade.title, tint: gradeTint(grade))
                                }
                            }

                            Text(statusSubtitle)
                                .font(.app(.body))
                                .foregroundColor(.secondary)
                                .lineSpacing(3)
                                .fixedSize(horizontal: false, vertical: true)

                            HStack(spacing: 8) {
                                Image(systemName: "server.rack")
                                    .font(.app(.caption))
                                    .foregroundColor(.secondary)
                                Text("测速节点：\(viewModel.progress.serverName)")
                                    .font(.app(.caption))
                                    .foregroundColor(.secondary)
                            }

                            if viewModel.isRunning {
                                ProgressView(value: viewModel.progress.progressFraction)
                                    .frame(maxWidth: 260)
                            }

                            HStack(spacing: 10) {
                                if viewModel.isRunning {
                                    Button {
                                        viewModel.cancelTest()
                                    } label: {
                                        HStack(spacing: 6) {
                                            Image(systemName: "stop.fill").font(.app(.caption))
                                            Text("停止测速").font(.app(.callout, weight: .semibold))
                                        }
                                        .padding(.horizontal, 18)
                                        .padding(.vertical, 8)
                                    }
                                    .buttonStyle(AppleSecondaryButtonStyle())
                                } else {
                                    Button {
                                        viewModel.startTest()
                                    } label: {
                                        HStack(spacing: 6) {
                                            Image(systemName: "speedometer").font(.app(.callout, weight: .semibold))
                                            Text(viewModel.progress.phase == .completed ? "重新测速" : "开始测速")
                                                .font(.app(.callout, weight: .semibold))
                                        }
                                        .padding(.horizontal, 22)
                                        .padding(.vertical, 9)
                                    }
                                    .buttonStyle(ApplePrimaryButtonStyle(gradient: ApplePalette.mintGradient))

                                    if viewModel.progress.phase == .completed {
                                        Button {
                                            viewModel.copyLatestResult()
                                        } label: {
                                            HStack(spacing: 5) {
                                                Image(systemName: "doc.on.doc").font(.app(.caption))
                                                Text("复制结果").font(.app(.body, weight: .medium))
                                            }
                                            .padding(.horizontal, 14)
                                            .padding(.vertical, 8.5)
                                        }
                                        .buttonStyle(AppleSecondaryButtonStyle())
                                    }
                                }
                            }
                            .padding(.top, 2)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.horizontal, 24)
                    .padding(.top, 16)

                    // 4 Metric Cards
                    HStack(spacing: 12) {
                        metricCard(
                            icon: "arrow.down.circle.fill",
                            tint: .green,
                            title: String(localized: "下载速度"),
                            value: viewModel.progress.downloadMbps.map(SpeedTestProgress.formatMbps) ?? "--",
                            subtitle: viewModel.progress.downloadMbps.map {
                                let peak = viewModel.progress.peakDownloadMbps ?? $0
                                return String(localized: "\(SpeedTestProgress.formatMBPerSec(fromMbps: $0)) · 峰值 \(SpeedTestProgress.formatMbps(peak))")
                            } ?? String(localized: "等待测量")
                        )

                        metricCard(
                            icon: "arrow.up.circle.fill",
                            tint: .blue,
                            title: String(localized: "上传速度"),
                            value: viewModel.progress.uploadMbps.map(SpeedTestProgress.formatMbps) ?? "--",
                            subtitle: viewModel.progress.uploadMbps.map {
                                let peak = viewModel.progress.peakUploadMbps ?? $0
                                return String(localized: "\(SpeedTestProgress.formatMBPerSec(fromMbps: $0)) · 峰值 \(SpeedTestProgress.formatMbps(peak))")
                            } ?? String(localized: "等待测量")
                        )

                        metricCard(
                            icon: "timer",
                            tint: .orange,
                            title: String(localized: "延迟 (Ping)"),
                            value: viewModel.progress.pingMs.map { String(format: "%.0f ms", $0) } ?? "--",
                            subtitle: String(localized: "HTTPS 往返耗时")
                        )

                        metricCard(
                            icon: "waveform.path.ecg",
                            tint: .purple,
                            title: String(localized: "抖动 (Jitter)"),
                            value: viewModel.progress.jitterMs.map { String(format: "%.1f ms", $0) } ?? "--",
                            subtitle: String(localized: "连接稳定性指标")
                        )
                    }
                    .padding(.horizontal, 22)

                    // Real-time Speed Curve Chart with Y-Axis Scales & Hover Inspection
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("吞吐速率曲线")
                                .font(.app(.body, weight: .semibold))
                            Text("悬停曲线可查看采样点速率")
                                .font(.app(.caption2))
                                .foregroundColor(.secondary.opacity(0.8))
                            Spacer()
                            HStack(spacing: 12) {
                                Label("下载", systemImage: "circle.fill")
                                    .font(.app(.caption2))
                                    .foregroundColor(.green)
                                Label("上传", systemImage: "circle.fill")
                                    .font(.app(.caption2))
                                    .foregroundColor(.blue)
                            }
                        }

                        SpeedCurveChart(
                            downloadSamples: viewModel.progress.downloadSamples,
                            uploadSamples: viewModel.progress.uploadSamples
                        )
                        .frame(height: 112)
                    }
                    .padding(14)
                    .background(cardSurface)
                    .padding(.horizontal, 22)

                    // Persisted History Records
                    historySection
                        .padding(.horizontal, 22)
                        .padding(.bottom, 18)
                }
            }
        }
    }

    private var topHeader: some View {
        ModuleHeaderView(
            title: String(localized: "网络测速"),
            subtitle: String(localized: "测量下载、上传速度和网络延迟")
        )
    }

    private var historySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("历史测速记录")
                    .font(.app(.body, weight: .semibold))
                ApplePillBadge(text: String(localized: "\(viewModel.history.count) 条"), tint: .secondary)
                Spacer()
                if !viewModel.history.isEmpty {
                    Button("清空记录") {
                        viewModel.clearHistory()
                    }
                    .font(.app(.caption, weight: .medium))
                    .buttonStyle(AppleSecondaryButtonStyle(horizontalPadding: 10, verticalPadding: 4))
                }
            }

            if viewModel.history.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.app(.callout))
                        .foregroundColor(.secondary)
                    Text("完成测速后将自动保存最近 12 次宽带测速记录，便于对比不同网络环境。")
                        .font(.app(.caption))
                        .foregroundColor(.secondary)
                    Spacer()
                }
                .padding(12)
                .background(cardSurface)
            } else {
                VStack(spacing: 0) {
                    ForEach(viewModel.history) { rec in
                        HStack(spacing: 12) {
                            Text(Self.historyDateFormatter.string(from: rec.testedAt))
                                .font(.app(.caption, weight: .medium, design: .rounded))
                                .monospacedDigit()
                                .foregroundColor(.secondary)
                                .frame(width: 82, alignment: .leading)

                            ApplePillBadge(text: rec.grade.title, tint: gradeTint(rec.grade))

                            HStack(spacing: 4) {
                                Image(systemName: "arrow.down")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundColor(.green)
                                Text(SpeedTestProgress.formatMbps(rec.downloadMbps))
                                    .font(.app(.caption, weight: .semibold, design: .rounded))
                                    .monospacedDigit()
                            }
                            .frame(width: 96, alignment: .leading)

                            HStack(spacing: 4) {
                                Image(systemName: "arrow.up")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundColor(.blue)
                                Text(SpeedTestProgress.formatMbps(rec.uploadMbps))
                                    .font(.app(.caption, weight: .medium, design: .rounded))
                                    .monospacedDigit()
                            }
                            .frame(width: 96, alignment: .leading)

                            Text(String(format: "Ping %.0f ms", rec.pingMs))
                                .font(.app(.caption, design: .rounded))
                                .monospacedDigit()
                                .foregroundColor(.secondary)

                            Spacer()

                            Text(rec.serverName)
                                .font(.app(.caption2))
                                .foregroundColor(.secondary.opacity(0.8))
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)

                        if rec.id != viewModel.history.last?.id {
                            Divider().opacity(0.35).padding(.horizontal, 12)
                        }
                    }
                }
                .background(cardSurface)
            }
        }
    }

    private var speedometerGauge: some View {
        let displayMbps = displayedSpeedMbps
        // Logarithmic normalization up to 1000 Mbps so 10-500 Mbps looks responsive
        let normalized: Double = min(1.0, max(0.0, log10(1.0 + displayMbps) / log10(1001.0)))
        let progressEnd: CGFloat = 0.14 + 0.72 * CGFloat(normalized)
        let activeColor: Color = {
            switch viewModel.progress.phase {
            case .uploading: return .blue
            case .failed: return .red
            default: return .green
            }
        }()
        let scaleMarks: [(mbps: Double, label: String)] = [
            (0, "0"),
            (10, "10"),
            (50, "50"),
            (200, "200"),
            (1000, "1G"),
        ]

        return GeometryReader { geo in
            let size: CGFloat = min(geo.size.width, geo.size.height)
            let center = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2 + 6)
            let ringDiameter: CGFloat = size - 38
            let labelRadius: CGFloat = ringDiameter / 2 + 23

            ZStack {
                // Radial Scale Ticks & Labels
                ForEach(0..<25, id: \.self) { idx in
                    gaugeTick(index: idx, center: center, ringDiameter: ringDiameter, normalized: normalized, activeColor: activeColor)
                }

                ForEach(scaleMarks, id: \.label) { mark in
                    gaugeLabel(mark.label, mbps: mark.mbps, center: center, radius: labelRadius)
                }

                // Track & Progress Arc
                Circle()
                    .trim(from: 0.14, to: 0.86)
                    .stroke(Color.primary.opacity(0.08), style: StrokeStyle(lineWidth: 13, lineCap: .round))
                    .rotationEffect(.degrees(90))
                    .frame(width: ringDiameter, height: ringDiameter)
                    .position(center)

                Circle()
                    .trim(from: 0.14, to: progressEnd)
                    .stroke(
                        LinearGradient(colors: [activeColor.opacity(0.72), activeColor], startPoint: .leading, endPoint: .trailing),
                        style: StrokeStyle(lineWidth: 13, lineCap: .round)
                    )
                    .rotationEffect(.degrees(90))
                    .frame(width: ringDiameter, height: ringDiameter)
                    .position(center)
                    .animation(.spring(response: 0.35, dampingFraction: 0.82), value: normalized)

                // Center Readout
                VStack(spacing: 2) {
                    Text(displayMbps >= 100 ? String(format: "%.0f", displayMbps) : String(format: "%.1f", displayMbps))
                        .font(.system(size: 32, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                    Text("Mbps")
                        .font(.app(.caption, weight: .semibold))
                        .foregroundColor(.secondary)
                    if displayMbps > 0 {
                        Text(SpeedTestProgress.formatMBPerSec(fromMbps: displayMbps))
                            .font(.app(.caption2, weight: .medium, design: .rounded))
                            .monospacedDigit()
                            .foregroundColor(activeColor)
                    }
                }
                .position(center)
            }
        }
    }

    // MARK: Gauge geometry
    // Kept out of the GeometryReader closure: mixed Double/CGFloat arithmetic inline there is too
    // slow for the type checker.

    /// Angle of a point on the gauge arc; matches trim(0.14...0.86) rotated 90°.
    private static func gaugeAngleRadians(forFraction fraction: Double) -> CGFloat {
        let degrees: Double = 140.4 + fraction * 259.2
        return CGFloat(degrees * Double.pi / 180.0)
    }

    private static func gaugePoint(center: CGPoint, angle: CGFloat, radius: CGFloat) -> CGPoint {
        let dx: CGFloat = cos(angle) * radius
        let dy: CGFloat = sin(angle) * radius
        return CGPoint(x: center.x + dx, y: center.y + dy)
    }

    private func gaugeTick(
        index: Int,
        center: CGPoint,
        ringDiameter: CGFloat,
        normalized: Double,
        activeColor: Color
    ) -> some View {
        let fraction: Double = Double(index) / 24.0
        let angle: CGFloat = Self.gaugeAngleRadians(forFraction: fraction)
        let isMajor: Bool = index % 6 == 0
        let radius: CGFloat = ringDiameter / 2
        let innerR: CGFloat = radius + 4
        let outerR: CGFloat = isMajor ? radius + 12 : radius + 8
        let start: CGPoint = Self.gaugePoint(center: center, angle: angle, radius: innerR)
        let end: CGPoint = Self.gaugePoint(center: center, angle: angle, radius: outerR)
        let color: Color = fraction <= normalized
            ? activeColor.opacity(0.75)
            : Color.primary.opacity(isMajor ? 0.22 : 0.10)
        let lineWidth: CGFloat = isMajor ? 1.5 : 1.0

        return Path { p in
            p.move(to: start)
            p.addLine(to: end)
        }
        .stroke(color, lineWidth: lineWidth)
    }

    private func gaugeLabel(_ label: String, mbps: Double, center: CGPoint, radius: CGFloat) -> some View {
        let fraction: Double = log10(1.0 + mbps) / log10(1001.0)
        let point: CGPoint = Self.gaugePoint(center: center, angle: Self.gaugeAngleRadians(forFraction: fraction), radius: radius)
        return Text(label)
            .font(.system(size: 8.5, weight: .medium, design: .rounded))
            .foregroundColor(.secondary.opacity(0.85))
            .position(point)
    }

    private var displayedSpeedMbps: Double {
        switch viewModel.progress.phase {
        case .downloading, .uploading:
            return viewModel.progress.currentMbps
        case .completed:
            return viewModel.progress.downloadMbps ?? 0
        default:
            return 0
        }
    }

    private var statusSubtitle: String {
        switch viewModel.progress.phase {
        case .idle:
            return String(localized: "点击「开始测速」测试当前 Mac 的实际网络下行/上行吞吐与往返延迟。")
        case .pinging:
            return String(localized: "正在向测速边缘节点发送多轮探测包以计算延迟与抖动...")
        case .downloading:
            return String(localized: "正在流式拉取测试负载，实时采样下载带宽峰值与均值...")
        case .uploading:
            return String(localized: "正在上传测试数据包，实时计算上行吞吐速率...")
        case .completed:
            return viewModel.progress.qualityGrade?.summary ?? String(localized: "测速已完成。")
        case .failed(let reason):
            return String(localized: "测速遇到网络问题：\(reason)")
        }
    }

    private func gradeTint(_ grade: NetworkQualityGrade) -> Color {
        switch grade {
        case .excellent: return .green
        case .good: return .blue
        case .fair: return .orange
        case .poor: return .red
        }
    }

    private func metricCard(
        icon: String,
        tint: Color,
        title: String,
        value: String,
        subtitle: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.app(.body))
                    .foregroundColor(tint)
                Text(title)
                    .font(.app(.caption, weight: .medium))
                    .foregroundColor(.secondary)
            }

            Text(value)
                .font(.app(.title, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundColor(.primary)
                .lineLimit(1)

            Text(subtitle)
                .font(.app(.caption2))
                .foregroundColor(.secondary)
                .lineLimit(1)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardSurface)
    }

    private var cardSurface: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(Color(nsColor: .controlBackgroundColor).opacity(0.75))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.8)
            )
    }
}

private struct SpeedCurveChart: View {
    let downloadSamples: [Double]
    let uploadSamples: [Double]

    @State private var hoverFraction: Double?

    private var niceMaxVal: Double {
        let rawMax = max(10.0, (downloadSamples + uploadSamples).max() ?? 10.0)
        let steps: [Double] = [20, 50, 100, 200, 300, 500, 750, 1000, 1500, 2000]
        for step in steps where rawMax <= step {
            return step
        }
        return ceil(rawMax / 500.0) * 500.0
    }

    var body: some View {
        let maxVal = niceMaxVal
        let hasData = downloadSamples.count > 1 || uploadSamples.count > 1

        HStack(spacing: 8) {
            // Left Y-Axis Scale Labels
            VStack(alignment: .trailing) {
                Text(formatAxis(maxVal))
                Spacer()
                Text(formatAxis(maxVal / 2))
                Spacer()
                Text("0")
            }
            .font(.system(size: 9, weight: .medium, design: .rounded))
            .monospacedDigit()
            .foregroundColor(.secondary.opacity(0.8))
            .frame(width: 42, alignment: .trailing)
            .padding(.vertical, 4)

            GeometryReader { geo in
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.primary.opacity(0.03))

                    // Horizontal Dashed Gridlines
                    Path { p in
                        let topY: CGFloat = 8
                        let midY: CGFloat = geo.size.height / 2
                        let botY: CGFloat = geo.size.height - 8
                        for y in [topY, midY, botY] {
                            p.move(to: CGPoint(x: 0, y: y))
                            p.addLine(to: CGPoint(x: geo.size.width, y: y))
                        }
                    }
                    .stroke(Color.primary.opacity(0.08), style: StrokeStyle(lineWidth: 0.8, dash: [3, 3]))

                    if downloadSamples.count > 1 {
                        areaPath(samples: downloadSamples, maxVal: maxVal, size: geo.size)
                            .fill(
                                LinearGradient(
                                    colors: [Color.green.opacity(0.24), Color.green.opacity(0.02)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                        curvePath(samples: downloadSamples, maxVal: maxVal, size: geo.size)
                            .stroke(Color.green, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    }

                    if uploadSamples.count > 1 {
                        areaPath(samples: uploadSamples, maxVal: maxVal, size: geo.size)
                            .fill(
                                LinearGradient(
                                    colors: [Color.blue.opacity(0.20), Color.blue.opacity(0.02)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                        curvePath(samples: uploadSamples, maxVal: maxVal, size: geo.size)
                            .stroke(Color.blue, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    }

                    if !hasData {
                        Text("测速开始后将在此绘制实时带宽曲线（单位：Mbps）")
                            .font(.app(.caption))
                            .foregroundColor(.secondary.opacity(0.75))
                    }

                    // Interactive Hover Crosshair & Sample Readout
                    if hasData, let frac = hoverFraction {
                        let xPos = CGFloat(frac) * geo.size.width
                        Path { p in
                            p.move(to: CGPoint(x: xPos, y: 6))
                            p.addLine(to: CGPoint(x: xPos, y: geo.size.height - 6))
                        }
                        .stroke(Color.primary.opacity(0.28), style: StrokeStyle(lineWidth: 1, dash: [2, 2]))

                        hoverCallout(for: frac)
                            .position(
                                x: min(max(82, xPos), max(82, geo.size.width - 82)),
                                y: 18
                            )
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let loc):
                        guard geo.size.width > 0 else { return }
                        hoverFraction = min(1.0, max(0.0, Double(loc.x / geo.size.width)))
                    case .ended:
                        hoverFraction = nil
                    }
                }
            }
        }
    }

    private func hoverCallout(for frac: Double) -> some View {
        let dlVal = sampleValue(in: downloadSamples, at: frac)
        let ulVal = sampleValue(in: uploadSamples, at: frac)
        return HStack(spacing: 8) {
            if let dlVal {
                Text("↓ \(SpeedTestProgress.formatMbps(dlVal))")
                    .foregroundColor(.green)
            }
            if let ulVal {
                Text("↑ \(SpeedTestProgress.formatMbps(ulVal))")
                    .foregroundColor(.blue)
            }
        }
        .font(.app(.caption2, weight: .semibold, design: .rounded))
        .monospacedDigit()
        .padding(.horizontal, 8)
        .padding(.vertical, 3.5)
        .background(
            Capsule(style: .continuous)
                .fill(.regularMaterial)
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.7)
                )
        )
    }

    private func sampleValue(in samples: [Double], at frac: Double) -> Double? {
        guard !samples.isEmpty else { return nil }
        let idx = min(samples.count - 1, max(0, Int((frac * Double(samples.count - 1)).rounded())))
        return samples[idx]
    }

    private func formatAxis(_ value: Double) -> String {
        if value >= 1000 {
            return String(format: "%.1fG", value / 1000.0)
        }
        return "\(Int(value.rounded()))M"
    }

    private func curvePath(samples: [Double], maxVal: Double, size: CGSize) -> Path {
        Path { path in
            let stepX = size.width / CGFloat(max(1, samples.count - 1))
            for (idx, val) in samples.enumerated() {
                let x = CGFloat(idx) * stepX
                let ratio = min(1.0, max(0.0, val / maxVal))
                let y = size.height - 8 - CGFloat(ratio) * (size.height - 16)
                if idx == 0 {
                    path.move(to: CGPoint(x: x, y: y))
                } else {
                    path.addLine(to: CGPoint(x: x, y: y))
                }
            }
        }
    }

    private func areaPath(samples: [Double], maxVal: Double, size: CGSize) -> Path {
        Path { path in
            guard samples.count > 1 else { return }
            let stepX = size.width / CGFloat(samples.count - 1)
            let baselineY = size.height - 8
            path.move(to: CGPoint(x: 0, y: baselineY))
            for (idx, val) in samples.enumerated() {
                let x = CGFloat(idx) * stepX
                let ratio = min(1.0, max(0.0, val / maxVal))
                let y = baselineY - CGFloat(ratio) * (size.height - 16)
                path.addLine(to: CGPoint(x: x, y: y))
            }
            path.addLine(to: CGPoint(x: size.width, y: baselineY))
            path.closeSubpath()
        }
    }
}
