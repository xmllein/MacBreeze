import AppKit
import CoreKit
import JunkCleanKit
import MonitorKit
import NetworkSpeedKit
import PrivacyGuardKit
import SwiftUI
import UninstallerKit
import XPCKit

@MainActor
final class PopoverViewModel: ObservableObject {
    @Published var snapshot: SystemMetricsSnapshot = .empty
    @Published var estimatedJunkBytes: UInt64 = 0
    @Published var isEstimatingJunk = false
    @Published var isCleaning = false
    @Published var isReleasingMemory = false
    @Published var statusMessage: String?
    @Published var statusMessageIsWarning = false
    @Published var highLoadAlertMessage: String?
    @Published var pendingTrashAlerts: [TrashedAppAlert] = []
    @Published var isCleaningLeftovers = false
    @Published var privacySnapshot: PrivacySnapshot = .idle
    @Published var privacySettings: PrivacyGuardSettings = PrivacyGuardSettings.load()
    @Published var activePrivacyAlert: PrivacyAlertNotification?
    @Published var speedTestProgress: SpeedTestProgress = SpeedTestProgress()

    private let scanner = JunkScanner()
    private let cleaner = JunkCleaner()
    private let uninstaller = AppUninstaller()
    private let helperClient = PrivilegedHelperClient()
    private let speedEngine = NetworkSpeedEngine()
    private var speedTestTask: Task<Void, Never>?
    private var statusDismissTask: Task<Void, Never>?
    var onDismissTrashAlert: ((String) -> Void)?
    var onPrivacySettingsChanged: ((PrivacyGuardSettings) -> Void)?
    var onDismissPrivacyAlert: (() -> Void)?
    var onDismissHighLoadAlert: (() -> Void)?

    func showStatus(_ message: String, isWarning: Bool = false, autoDismissAfter seconds: Double? = 3.5) {
        statusDismissTask?.cancel()
        statusMessageIsWarning = isWarning
        statusMessage = message
        guard let seconds, seconds > 0 else { return }
        statusDismissTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.statusMessage = nil
        }
    }

    func dismissStatusMessage() {
        statusDismissTask?.cancel()
        statusDismissTask = nil
        statusMessage = nil
    }

    func dismissHighLoadAlert() {
        highLoadAlertMessage = nil
        onDismissHighLoadAlert?()
    }

    // Ephemeral downsampled (40x40px) icon cache; discarded when PopoverViewModel is released on close.
    private var iconCache: [String: NSImage] = [:]

    func icon(for entry: ProcessMemoryEntry) -> NSImage {
        if let cached = iconCache[entry.id] {
            return cached
        }
        let downsampled: NSImage = autoreleasepool {
            let raw: NSImage
            if let app = NSRunningApplication(processIdentifier: entry.pid), let appIcon = app.icon {
                raw = appIcon
            } else if let appPath = entry.appPath {
                raw = NSWorkspace.shared.icon(forFile: appPath)
            } else if let bundleID = entry.bundleIdentifier,
                      let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
                raw = NSWorkspace.shared.icon(forFile: url.path)
            } else {
                raw = NSWorkspace.shared.icon(for: .applicationBundle)
            }
            return Self.downsampleIcon(raw, pointSize: 20, scale: 2)
        }
        if iconCache.count >= 64 {
            iconCache.removeAll(keepingCapacity: true)
        }
        iconCache[entry.id] = downsampled
        return downsampled
    }

    /// Rasterizes a multi-representation app icon (which often embeds 512/1024px bitmaps)
    /// into a single compact 40x40px CGImage-backed NSImage (~6 KB instead of 1-4 MB).
    private static func downsampleIcon(_ image: NSImage, pointSize: CGFloat, scale: CGFloat) -> NSImage {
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

    func refreshJunkEstimate() {
        guard !isEstimatingJunk else { return }
        isEstimatingJunk = true
        Task {
            let rules = (try? RuleLoader.loadDefaultRules()) ?? []
            let bytes = await scanner.quickEstimateBytes(rules: rules)
            self.estimatedJunkBytes = bytes
            self.isEstimatingJunk = false
        }
    }

    func quickClean() {
        guard !isCleaning else { return }
        isCleaning = true
        showStatus(String(localized: "正在快速清理..."), autoDismissAfter: nil)
        Task {
            let rules = ((try? RuleLoader.loadDefaultRules()) ?? [])
                .filter { $0.riskLevel == .recommended && !$0.requiresRoot }
            var results: [RuleScanResult] = []
            for await update in scanner.scan(rules: rules) {
                if let res = update.latestResult {
                    results.append(res)
                }
            }
            let summary = await cleaner.clean(results: results)
            self.estimatedJunkBytes = 0
            self.isCleaning = false
            self.showStatus(String(localized: "已释放 \(ByteFormatter.formatBytes(summary.freedBytes))"))
        }
    }

    func releaseMemory() {
        guard !isReleasingMemory else { return }
        isReleasingMemory = true
        showStatus(String(localized: "正在释放内存..."), autoDismissAfter: nil)
        Task {
            let purged = await helperClient.purgeMemory()
            self.isReleasingMemory = false
            self.showStatus(
                purged ? String(localized: "已通过特权服务释放缓存内存") : String(localized: "已触发轻量内存整理（安装特权助手可深度释放）"),
                isWarning: !purged,
                autoDismissAfter: 4.5
            )
        }
    }

    func terminateProcess(_ entry: ProcessMemoryEntry) {
        if let app = NSRunningApplication(processIdentifier: entry.pid) {
            app.terminate()
            showStatus(String(localized: "已请求关闭 \(entry.name)"))
        } else {
            showStatus(String(localized: "无法温和退出系统或后台进程 \(entry.name)"), isWarning: true)
        }
    }

    func cleanTrashAlert(_ alert: TrashedAppAlert) {
        guard !isCleaningLeftovers else { return }
        isCleaningLeftovers = true
        showStatus(String(localized: "正在清理 \(alert.appName) 残留..."), autoDismissAfter: nil)
        Task {
            let summary = await uninstaller.uninstall(
                appName: alert.appName,
                bundlePath: nil,
                bundleIdentifier: alert.bundleIdentifier,
                leftovers: alert.leftovers,
                moveToTrash: true
            )
            self.isCleaningLeftovers = false
            self.pendingTrashAlerts.removeAll { $0.id == alert.id }
            self.onDismissTrashAlert?(alert.id)
            self.showStatus(String(localized: "已清理 \(alert.appName) 残留 \(ByteFormatter.formatBytes(summary.freedBytes))"))
        }
    }

    func dismissTrashAlert(_ alert: TrashedAppAlert) {
        pendingTrashAlerts.removeAll { $0.id == alert.id }
        onDismissTrashAlert?(alert.id)
    }

    func updatePrivacySettings(_ newSettings: PrivacyGuardSettings) {
        privacySettings = newSettings
        newSettings.save()
        onPrivacySettingsChanged?(newSettings)
    }

    func dismissPrivacyAlert() {
        activePrivacyAlert = nil
        onDismissPrivacyAlert?()
    }

    func toggleQuickSpeedTest() {
        if speedTestProgress.phase.isRunning {
            speedTestTask?.cancel()
            speedTestTask = nil
            speedTestProgress = SpeedTestProgress(phase: .idle)
            return
        }
        speedTestTask?.cancel()
        speedTestProgress = SpeedTestProgress(phase: .pinging, progressFraction: 0.05)
        speedTestTask = Task {
            for await update in speedEngine.runSpeedTest() {
                if Task.isCancelled { break }
                self.speedTestProgress = update
            }
        }
    }

    func cancelBackgroundTasks() {
        speedTestTask?.cancel()
        speedTestTask = nil
        statusDismissTask?.cancel()
        statusDismissTask = nil
    }
}

/// Zero-allocation-per-tick AppKit view rendered inside `NSStatusBarButton`.
/// Dynamically adapts width and visible columns to `MenuBarDisplaySettings` for notch MacBooks.
@MainActor
private final class StatusBarMetricsView: NSView {
    private let cpuValueLabel: NSTextField
    private let cpuTitleLabel: NSTextField
    private let memValueLabel: NSTextField
    private let memTitleLabel: NSTextField
    private let upSpeedLabel: NSTextField
    private let downSpeedLabel: NSTextField
    private let div1: NSBox
    private let div2: NSBox
    private let fallbackIconView: NSImageView
    private let privacyDot: NSBox

    private var displaySettings: MenuBarDisplaySettings
    private var lastCPU = ""
    private var lastMEM = ""
    private var lastUp = ""
    private var lastDown = ""
    private var lastCPUHigh = false
    private var lastMEMHigh = false
    private var isPrivacyActive = false

    init(frame frameRect: NSRect, settings: MenuBarDisplaySettings) {
        self.displaySettings = settings
        let valueFont = Self.valueFont(for: settings)
        let labelFont = NSFont.systemFont(ofSize: MenuBarDisplaySettings.captionPointSize, weight: .regular)
        let speedFont = Self.speedFont(for: settings)

        cpuValueLabel = Self.makeLabel(font: valueFont, color: .labelColor, alignment: .center)
        cpuTitleLabel = Self.makeLabel(font: labelFont, color: .secondaryLabelColor, alignment: .center, text: "CPU")
        memValueLabel = Self.makeLabel(font: valueFont, color: .labelColor, alignment: .center)
        memTitleLabel = Self.makeLabel(font: labelFont, color: .secondaryLabelColor, alignment: .center, text: "MEM")
        upSpeedLabel = Self.makeLabel(font: speedFont, color: .labelColor, alignment: .left)
        downSpeedLabel = Self.makeLabel(font: speedFont, color: .labelColor, alignment: .left)
        div1 = Self.makeDivider(frame: .zero)
        div2 = Self.makeDivider(frame: .zero)

        fallbackIconView = NSImageView()
        fallbackIconView.image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: "MacBreeze")
        fallbackIconView.contentTintColor = .labelColor
        fallbackIconView.imageScaling = .scaleProportionallyDown

        privacyDot = NSBox(frame: NSRect(x: 0, y: 0, width: 5.5, height: 5.5))
        privacyDot.boxType = .custom
        privacyDot.borderWidth = 0
        privacyDot.cornerRadius = 2.75
        privacyDot.fillColor = .systemRed
        privacyDot.isHidden = true

        super.init(frame: frameRect)
        wantsLayer = false

        for subview in [cpuValueLabel, cpuTitleLabel, div1, memValueLabel, memTitleLabel, div2, upSpeedLabel, downSpeedLabel, fallbackIconView, privacyDot] {
            addSubview(subview)
        }
        apply(settings: settings)
        update(cpuPercent: 0, memPercent: 0, upBytesPerSec: 0, downBytesPerSec: 0, privacyActive: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // Pass all mouse events through to the parent NSStatusBarButton.
    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    func apply(settings: MenuBarDisplaySettings) {
        displaySettings = settings

        cpuValueLabel.font = Self.valueFont(for: settings)
        memValueLabel.font = Self.valueFont(for: settings)
        upSpeedLabel.font = Self.speedFont(for: settings)
        downSpeedLabel.font = Self.speedFont(for: settings)

        let anyVisible = settings.showCPU || settings.showMemory || settings.showNetworkSpeed
        fallbackIconView.isHidden = anyVisible
        cpuValueLabel.isHidden = !settings.showCPU
        cpuTitleLabel.isHidden = !settings.showCPU || settings.compactMode
        memValueLabel.isHidden = !settings.showMemory
        memTitleLabel.isHidden = !settings.showMemory || settings.compactMode
        upSpeedLabel.isHidden = !settings.showNetworkSpeed
        downSpeedLabel.isHidden = !settings.showNetworkSpeed

        setFrameSize(NSSize(width: settings.estimatedStatusItemWidth, height: max(frame.height, 22)))
        layoutColumns()
        privacyDot.isHidden = !(isPrivacyActive && settings.showPrivacyIndicator)
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        layoutColumns()
    }

    /// Places the columns, centered in the status item's actual height: the menu bar is taller
    /// on MacBooks with a notch than the classic 22 pt.
    private func layoutColumns() {
        let settings = displaySettings
        let height = max(bounds.height, 22)
        let metricWidth = settings.metricColumnWidth
        let speedWidth = settings.speedColumnWidth
        let dividerGap = MenuBarDisplaySettings.dividerGap

        // Line boxes, a little taller than the point sizes so descenders are not clipped.
        let valueHeight = ceil(settings.valuePointSize * 1.2)
        let captionHeight = ceil(MenuBarDisplaySettings.captionPointSize * 1.2)
        let speedLineHeight = ceil(settings.speedPointSize * 1.2)
        // The caption tucks slightly under the value, as in a two-line readout.
        let stackHeight = valueHeight + captionHeight - 2
        let stackBottom = floor((height - stackHeight) / 2)
        let singleLineBottom = floor((height - valueHeight) / 2)
        let speedBottom = floor((height - speedLineHeight * 2 + 1) / 2)
        let dividerHeight = min(16, height - 8)
        let dividerBottom = floor((height - dividerHeight) / 2)

        div1.isHidden = true
        div2.isHidden = true

        let anyVisible = settings.showCPU || settings.showMemory || settings.showNetworkSpeed
        guard anyVisible else {
            fallbackIconView.frame = NSRect(x: 6, y: floor((height - 16) / 2), width: 16, height: 16)
            privacyDot.frame = NSRect(x: max(2, bounds.width - 7.5), y: height - 8.5, width: 5.5, height: 5.5)
            return
        }

        var x: CGFloat = 2
        var dividerIndex = 0
        func placeDivider(at posX: CGFloat) {
            let target = dividerIndex == 0 ? div1 : div2
            target.frame = NSRect(x: posX, y: dividerBottom, width: 1.0, height: dividerHeight)
            target.isHidden = false
            dividerIndex += 1
        }

        func placeMetric(value: NSTextField, caption: NSTextField) {
            if settings.compactMode {
                value.frame = NSRect(x: x, y: singleLineBottom, width: metricWidth, height: valueHeight)
            } else {
                caption.frame = NSRect(x: x, y: stackBottom, width: metricWidth, height: captionHeight)
                value.frame = NSRect(x: x, y: stackBottom + captionHeight - 2, width: metricWidth, height: valueHeight)
            }
            x += metricWidth
        }

        if settings.showCPU {
            placeMetric(value: cpuValueLabel, caption: cpuTitleLabel)
            if settings.showMemory || settings.showNetworkSpeed {
                placeDivider(at: x + 2)
                x += dividerGap
            }
        }

        if settings.showMemory {
            placeMetric(value: memValueLabel, caption: memTitleLabel)
            if settings.showNetworkSpeed {
                placeDivider(at: x + 2)
                x += dividerGap
            }
        }

        if settings.showNetworkSpeed {
            downSpeedLabel.frame = NSRect(x: x + 1, y: speedBottom, width: speedWidth, height: speedLineHeight)
            upSpeedLabel.frame = NSRect(x: x + 1, y: speedBottom + speedLineHeight - 1, width: speedWidth, height: speedLineHeight)
        }

        privacyDot.frame = NSRect(x: max(2, bounds.width - 7.5), y: height - 8.5, width: 5.5, height: 5.5)
    }

    private static func valueFont(for settings: MenuBarDisplaySettings) -> NSFont {
        NSFont.monospacedDigitSystemFont(ofSize: settings.valuePointSize, weight: .medium)
    }

    private static func speedFont(for settings: MenuBarDisplaySettings) -> NSFont {
        NSFont.monospacedDigitSystemFont(ofSize: settings.speedPointSize, weight: .regular)
    }

    func update(
        cpuPercent: Double,
        memPercent: Double,
        upBytesPerSec: Double,
        downBytesPerSec: Double,
        privacyActive: Bool
    ) {
        let cpuStr = "\(Int(min(999, max(0, cpuPercent)).rounded()))%"
        if cpuStr != lastCPU {
            lastCPU = cpuStr
            cpuValueLabel.stringValue = cpuStr
        }
        let cpuHigh = cpuPercent >= 85
        if cpuHigh != lastCPUHigh {
            lastCPUHigh = cpuHigh
            cpuValueLabel.textColor = cpuHigh ? .systemOrange : .labelColor
        }

        let memStr = "\(Int(min(100, max(0, memPercent)).rounded()))%"
        if memStr != lastMEM {
            lastMEM = memStr
            memValueLabel.stringValue = memStr
        }
        let memHigh = memPercent >= 85
        if memHigh != lastMEMHigh {
            lastMEMHigh = memHigh
            memValueLabel.textColor = memHigh ? .systemOrange : .labelColor
        }

        let upStr = "↑ " + ByteFormatter.formatCompactSpeed(upBytesPerSec)
        if upStr != lastUp {
            lastUp = upStr
            upSpeedLabel.stringValue = upStr
        }

        let downStr = "↓ " + ByteFormatter.formatCompactSpeed(downBytesPerSec)
        if downStr != lastDown {
            lastDown = downStr
            downSpeedLabel.stringValue = downStr
        }

        if privacyActive != isPrivacyActive {
            isPrivacyActive = privacyActive
            privacyDot.isHidden = !(privacyActive && displaySettings.showPrivacyIndicator)
        }
    }

    private static func makeLabel(
        font: NSFont,
        color: NSColor,
        alignment: NSTextAlignment,
        text: String = ""
    ) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = font
        label.textColor = color
        label.alignment = alignment
        label.lineBreakMode = .byClipping
        label.maximumNumberOfLines = 1
        label.isBezeled = false
        label.drawsBackground = false
        label.isEditable = false
        label.isSelectable = false
        return label
    }

    private static func makeDivider(frame: NSRect) -> NSBox {
        let box = NSBox(frame: frame)
        box.boxType = .custom
        box.borderWidth = 0
        box.fillColor = NSColor.separatorColor
        return box
    }
}

@MainActor
final class StatusBarController: NSObject, NSPopoverDelegate {
    private let statusItem: NSStatusItem
    private let popover: NSPopover
    private let metricsView: StatusBarMetricsView
    private let sampler = SystemMetricsSampler()
    private let trashWatcher = TrashAppWatcher()
    private let privacyMonitor = PrivacyDeviceMonitor(persistToSharedStore: true)
    private let helperClient = PrivilegedHelperClient()
    private var menuBarSettings = MenuBarDisplaySettings.load()
    private var privacySettings = PrivacyGuardSettings.load()
    private var lastPrivacySnapshot: PrivacySnapshot = .idle
    private var activePrivacyAlert: PrivacyAlertNotification?
    private var activeHighLoadAlert: String?
    private var consecutiveHighLoadTicks = 0
    private var highLoadDismissedUntil: Date = .distantPast
    private var pendingTrashAlerts: [TrashedAppAlert] = []
    private var lastSnapshot: SystemMetricsSnapshot = .empty
    private var sampleTimer: Timer?
    private var teardownWorkItem: DispatchWorkItem?
    private weak var activeViewModel: PopoverViewModel?

    override init() {
        let initialSettings = MenuBarDisplaySettings.load()
        let initialWidth = initialSettings.estimatedStatusItemWidth
        self.menuBarSettings = initialSettings
        // Fixed-width status item per layout config eliminates horizontal menu bar jitter when numbers change.
        self.statusItem = NSStatusBar.system.statusItem(withLength: initialWidth)
        self.popover = NSPopover()
        self.metricsView = StatusBarMetricsView(
            frame: NSRect(x: 0, y: 0, width: initialWidth, height: 22),
            settings: initialSettings
        )
        super.init()

        popover.behavior = .transient
        popover.animates = true
        popover.contentSize = NSSize(width: 360, height: 520)
        popover.delegate = self

        configureStatusButton()
        startLowOverheadTimer()
        startTrashWatcher()
        observePrivacySettingsSync()
        observeMenuBarSettingsSync()
    }

    private func observeMenuBarSettingsSync() {
        DistributedNotificationCenter.default().addObserver(
            forName: MenuBarDisplaySettings.changedNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let updated = MenuBarDisplaySettings.load()
                self.menuBarSettings = updated
                let newWidth = updated.estimatedStatusItemWidth
                self.statusItem.length = newWidth
                self.metricsView.apply(settings: updated)
                if let button = self.statusItem.button {
                    self.metricsView.frame = button.bounds
                }
            }
        }
    }

    private func observePrivacySettingsSync() {
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.macbreeze.privacySettingsChanged"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.privacySettings = PrivacyGuardSettings.load()
                self.activeViewModel?.privacySettings = self.privacySettings
            }
        }
    }

    private func startTrashWatcher() {
        trashWatcher.start { [weak self] alert in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if !self.pendingTrashAlerts.contains(where: { $0.id == alert.id }) {
                    self.pendingTrashAlerts.insert(alert, at: 0)
                }
                self.activeViewModel?.pendingTrashAlerts = self.pendingTrashAlerts
                DistributedNotificationCenter.default().postNotificationName(
                    Notification.Name("com.macbreeze.trashedAppDetected"),
                    object: alert.appName,
                    userInfo: nil,
                    deliverImmediately: true
                )
            }
        }
    }

    private func configureStatusButton() {
        guard let button = statusItem.button else { return }
        button.title = ""
        button.image = nil
        metricsView.frame = button.bounds
        metricsView.autoresizingMask = [.width, .height]
        button.addSubview(metricsView)
        button.target = self
        button.action = #selector(handleStatusButtonClick(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
    }

    private func startLowOverheadTimer() {
        let timer = Timer(
            timeInterval: 1.5,
            target: self,
            selector: #selector(handleTimerTick),
            userInfo: nil,
            repeats: true
        )
        timer.tolerance = 0.25
        RunLoop.main.add(timer, forMode: .common)
        self.sampleTimer = timer
        tick()
    }

    @objc private func handleTimerTick() {
        tick()
    }

    private func tick() {
        autoreleasepool {
            let isPopoverOpen = popover.isShown
            let snapshot = sampler.sample(includeDetailed: isPopoverOpen)
            lastSnapshot = snapshot

            let shouldPollPrivacy = isPopoverOpen
                || privacySettings.cameraGuardEnabled
                || privacySettings.microphoneGuardEnabled
                || privacySettings.screenGuardEnabled
                || menuBarSettings.showPrivacyIndicator

            if shouldPollPrivacy {
                let outcome = privacyMonitor.poll(settings: privacySettings)
                lastPrivacySnapshot = outcome.snapshot
                if let alert = outcome.newlyTriggeredAlerts.first {
                    activePrivacyAlert = alert
                } else if !outcome.snapshot.anyActive {
                    activePrivacyAlert = nil
                }

                if isPopoverOpen, let vm = activeViewModel {
                    vm.privacySnapshot = outcome.snapshot
                    vm.activePrivacyAlert = activePrivacyAlert
                }
            }

            metricsView.update(
                cpuPercent: snapshot.cpuPercent,
                memPercent: snapshot.memory.usagePercent,
                upBytesPerSec: snapshot.network.uploadBytesPerSec,
                downBytesPerSec: snapshot.network.downloadBytesPerSec,
                privacyActive: lastPrivacySnapshot.anyActive
            )

            if isPopoverOpen, let vm = activeViewModel {
                vm.snapshot = snapshot
            }

            evaluateHighLoad(snapshot: snapshot, isPopoverOpen: isPopoverOpen)
        }
    }

    @objc private func handleStatusButtonClick(_ sender: AnyObject?) {
        if let event = NSApp.currentEvent,
           event.type == .rightMouseUp || (event.type == .leftMouseUp && event.modifierFlags.contains(.control))
        {
            showStatusContextMenu()
            return
        }
        togglePopover(sender)
    }

    private func showStatusContextMenu() {
        if popover.isShown {
            popover.performClose(nil)
        }
        let menu = NSMenu()
        menu.addItem(makeMenuItem(title: String(localized: "打开 MacBreeze"), action: #selector(menuOpenHome)))
        menu.addItem(makeMenuItem(title: String(localized: "开始智能扫描"), action: #selector(menuOpenSmartScan)))
        menu.addItem(makeMenuItem(title: String(localized: "释放缓存内存"), action: #selector(menuReleaseMemory)))
        menu.addItem(.separator())
        menu.addItem(makeMenuItem(title: String(localized: "磁盘空间分析"), action: #selector(menuOpenSpaceAnalyzer)))
        menu.addItem(makeMenuItem(title: String(localized: "应用卸载"), action: #selector(menuOpenUninstaller)))
        menu.addItem(makeMenuItem(title: String(localized: "隐私设备守护"), action: #selector(menuOpenPrivacyGuard)))
        menu.addItem(makeMenuItem(title: String(localized: "网络测速"), action: #selector(menuOpenNetworkSpeed)))
        menu.addItem(makeMenuItem(title: String(localized: "硬件信息"), action: #selector(menuOpenHardware)))
        menu.addItem(.separator())
        menu.addItem(makeMenuItem(title: String(localized: "设置与权限…"), action: #selector(menuOpenSettings)))
        menu.addItem(makeMenuItem(title: String(localized: "退出菜单栏监控"), action: #selector(menuQuitAgent)))

        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    private func makeMenuItem(title: String, action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    @objc private func menuOpenHome() { launchMainApp(route: nil) }
    @objc private func menuOpenSmartScan() { launchMainApp(route: "smart_scan") }
    @objc private func menuOpenSpaceAnalyzer() { launchMainApp(route: "space_analyze") }
    @objc private func menuOpenUninstaller() { launchMainApp(route: "uninstaller") }
    @objc private func menuOpenPrivacyGuard() { launchMainApp(route: "privacy") }
    @objc private func menuOpenNetworkSpeed() { launchMainApp(route: "network_speed") }
    @objc private func menuOpenHardware() { launchMainApp(route: "hardware") }
    @objc private func menuOpenSettings() { launchMainApp(route: "settings") }
    @objc private func menuQuitAgent() { NSApp.terminate(nil) }
    @objc private func menuReleaseMemory() {
        Task { _ = await helperClient.purgeMemory() }
    }

    @objc private func togglePopover(_ sender: AnyObject?) {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(sender)
            return
        }

        teardownWorkItem?.cancel()
        teardownWorkItem = nil

        // Lazy-create SwiftUI view tree + ViewModel only when Popover is actually opened
        if popover.contentViewController == nil {
            let vm = PopoverViewModel()
            // Preserve the 1.5s CPU/network delta window; only refresh detailed process/disk fields on open.
            vm.snapshot = sampler.sampleDetailedOnly(base: lastSnapshot)
            vm.pendingTrashAlerts = pendingTrashAlerts
            vm.privacySnapshot = lastPrivacySnapshot
            vm.privacySettings = privacySettings
            vm.activePrivacyAlert = activePrivacyAlert
            vm.highLoadAlertMessage = activeHighLoadAlert
            vm.onDismissTrashAlert = { [weak self] id in
                self?.pendingTrashAlerts.removeAll { $0.id == id }
            }
            vm.onPrivacySettingsChanged = { [weak self] updated in
                guard let self else { return }
                self.privacySettings = updated
                if !updated.highLoadAlertEnabled {
                    self.activeHighLoadAlert = nil
                    self.consecutiveHighLoadTicks = 0
                    self.activeViewModel?.highLoadAlertMessage = nil
                }
            }
            vm.onDismissPrivacyAlert = { [weak self] in
                self?.activePrivacyAlert = nil
            }
            vm.onDismissHighLoadAlert = { [weak self] in
                self?.activeHighLoadAlert = nil
                self?.consecutiveHighLoadTicks = 0
                self?.highLoadDismissedUntil = Date().addingTimeInterval(300)
            }
            vm.refreshJunkEstimate()
            self.activeViewModel = vm

            let view = PopoverContentView(
                viewModel: vm,
                onOpenMainApp: { [weak self] route in
                    self?.popover.performClose(nil)
                    self?.launchMainApp(route: route)
                },
                onQuitAgent: {
                    NSApp.terminate(nil)
                }
            )
            popover.contentViewController = NSHostingController(rootView: view)
        }

        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func evaluateHighLoad(snapshot: SystemMetricsSnapshot, isPopoverOpen: Bool) {
        guard privacySettings.highLoadAlertEnabled else {
            if activeHighLoadAlert != nil {
                activeHighLoadAlert = nil
                if isPopoverOpen { activeViewModel?.highLoadAlertMessage = nil }
            }
            consecutiveHighLoadTicks = 0
            return
        }

        let cpuHigh = snapshot.cpuPercent >= 90
        let memHigh = snapshot.memory.usagePercent >= 90

        if cpuHigh || memHigh {
            consecutiveHighLoadTicks += 1
            if consecutiveHighLoadTicks >= 3 && Date() >= highLoadDismissedUntil {
                let message: String
                if cpuHigh && memHigh {
                    message = String(localized: "CPU（\(Int(snapshot.cpuPercent.rounded()))%）与内存（\(Int(snapshot.memory.usagePercent.rounded()))%）持续高负载")
                } else if cpuHigh {
                    message = String(localized: "CPU 负载持续偏高（\(Int(snapshot.cpuPercent.rounded()))%），可检查下方高占用进程")
                } else {
                    message = String(localized: "内存占用持续偏高（\(Int(snapshot.memory.usagePercent.rounded()))%），建议释放缓存或退出应用")
                }
                activeHighLoadAlert = message
                if isPopoverOpen { activeViewModel?.highLoadAlertMessage = message }
            }
        } else if snapshot.cpuPercent < 80 && snapshot.memory.usagePercent < 80 {
            consecutiveHighLoadTicks = 0
            if activeHighLoadAlert != nil {
                activeHighLoadAlert = nil
                if isPopoverOpen { activeViewModel?.highLoadAlertMessage = nil }
            }
        }
    }

    func popoverDidClose(_ notification: Notification) {
        // Release SwiftUI view hierarchy and App icon cache 5s after closing to keep idle RSS ~15MB
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.popover.isShown else { return }
            self.activeViewModel?.cancelBackgroundTasks()
            self.popover.contentViewController = nil
            self.activeViewModel = nil
        }
        teardownWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 5.0, execute: work)
    }

    private static let mainAppBundleID = "com.macbreeze.main"
    private static let activateMainWindowNotification = Notification.Name("com.macbreeze.activateMainWindow")

    private static func findRunningMainApp() -> NSRunningApplication? {
        NSWorkspace.shared.runningApplications.first { app in
            guard !app.isTerminated else { return false }
            if app.bundleIdentifier == mainAppBundleID {
                return true
            }
            let exeName = app.executableURL?.lastPathComponent
            return exeName == "MainApp" || exeName == "MacBreeze"
        }
    }

    private func launchMainApp(route: String? = nil) {
        if let existing = Self.findRunningMainApp() {
            existing.unhide()
            existing.activate(options: [.activateIgnoringOtherApps])
            DistributedNotificationCenter.default().postNotificationName(
                Self.activateMainWindowNotification,
                object: route,
                userInfo: nil,
                deliverImmediately: true
            )
            return
        }

        let bundleURL = Bundle.main.bundleURL
        let candidateApp = bundleURL
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()

        if candidateApp.pathExtension == "app", FileManager.default.fileExists(atPath: candidateApp.path) {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            config.createsNewApplicationInstance = false
            if let route, !route.isEmpty {
                config.arguments = ["--route", route]
            }
            NSWorkspace.shared.openApplication(at: candidateApp, configuration: config)
            return
        }

        let exeURL = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
        let siblingMain = exeURL.deletingLastPathComponent().appendingPathComponent("MainApp")
        if FileManager.default.isExecutableFile(atPath: siblingMain.path) {
            let proc = Process()
            proc.executableURL = siblingMain
            if let route, !route.isEmpty {
                proc.arguments = ["--route", route]
            }
            try? proc.run()
        }
    }
}
