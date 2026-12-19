import AppKit
import CoreKit
import Foundation
import JunkCleanKit
import MonitorKit

enum AppScreen {
    case home
    case scanning
    case results
    case cleaned(CleanSummary)
    case uninstaller
    case spaceAnalyzer
    case largeFiles
    case startupManager
    case duplicateFiles
    case similarPhotos
    case privacyGuard
    case networkSpeed
    case hardware
    case settings
}

enum SidebarDestination: Hashable {
    case smartCare
    case category(JunkCategory)
    case monitor
    case upcoming(String)
}

enum MacHealthLevel {
    case optimal
    case attention
    case warning

    var badgeText: String {
        switch self {
        case .optimal: return String(localized: "空间充裕")
        case .attention: return String(localized: "建议整理")
        case .warning: return String(localized: "空间偏紧")
        }
    }
}

struct MacQuickHealth: Equatable {
    let diskUsedPercent: Double
    let diskAvailableBytes: UInt64
    let diskTotalBytes: UInt64
    let memoryUsedPercent: Double

    var level: MacHealthLevel {
        if diskUsedPercent >= 85 {
            return .warning
        } else if diskUsedPercent >= 70 || memoryUsedPercent >= 80 {
            return .attention
        } else {
            return .optimal
        }
    }

    var guidanceCopy: String {
        switch level {
        case .warning:
            return String(localized: "磁盘空间已使用 \(Int(diskUsedPercent.rounded()))%，建议立即扫描并清理可安全释放的系统与应用缓存。")
        case .attention:
            return String(localized: "当前可用空间 \(ByteFormatter.formatBytes(diskAvailableBytes))，定期体检可清除浏览器与应用临时缓存，保持流畅。")
        case .optimal:
            return String(localized: "当前可用空间 \(ByteFormatter.formatBytes(diskAvailableBytes))，状态良好。随时可以扫描一下隐藏的缓存与日志。")
        }
    }
}

@MainActor
final class MainViewModel: ObservableObject {
    @Published var screen: AppScreen = .home {
        didSet { recordVisit(from: oldValue) }
    }
    /// Pages visited before the current one, newest last, for the back button and ⌘[.
    @Published private(set) var backStack: [String] = []
    @Published var selectedDestination: SidebarDestination = .smartCare
    /// Window layout choice the user made last time; restored on the next launch.
    @Published var isSidebarExpanded: Bool = MainViewModel.storedFlag(LayoutKey.sidebarExpanded, default: true) {
        didSet { UserDefaults.standard.set(isSidebarExpanded, forKey: LayoutKey.sidebarExpanded) }
    }
    @Published var currentScanPath: String = ""
    @Published var progressFraction: Double = 0
    @Published var completedRulesCount: Int = 0
    @Published var totalRulesCount: Int = 0
    @Published var totalFoundBytes: UInt64 = 0
    @Published var results: [RuleScanResult] = []
    @Published var isCleaning: Bool = false
    /// Progress of the running clean; nil when no clean is running.
    @Published private(set) var cleanProgress: CleanProgress?
    /// Items the user chose to keep inside otherwise selected rules: rule id → (path → size).
    /// The paths are the units `JunkCleaner.itemsToRemove(for:)` lists.
    @Published private(set) var excludedItems: [String: [String: UInt64]] = [:]
    @Published var errorBanner: String?
    @Published var quickHealth: MacQuickHealth?
    @Published var selectedFeatureID: String?
    @Published var activeScanCategory: JunkCategory?
    @Published var isMenuBarAgentRunning: Bool = false
    /// True while a Smart Scan is in progress, whichever screen is showing: the scan keeps
    /// running when the user moves to another tool.
    @Published private(set) var isSmartScanRunning: Bool = false

    let registeredFeatures: [FeatureDescriptor] = [
        FeatureDescriptor(id: "large_file", iconName: "folder.badge.gearshape", title: String(localized: "大文件清理"), subtitle: String(localized: "找出占空间多的文件"), stage: .ready),
        FeatureDescriptor(id: "duplicate_file", iconName: "square.on.square", title: String(localized: "重复文件清理"), subtitle: String(localized: "找出内容完全相同的文件"), stage: .ready),
        FeatureDescriptor(id: "similar_photo", iconName: "photo.on.rectangle.angled", title: String(localized: "相似照片清理"), subtitle: String(localized: "找出连拍和相似的照片"), stage: .ready),
        FeatureDescriptor(id: "uninstaller", iconName: "trash", title: String(localized: "应用卸载"), subtitle: String(localized: "连同残留文件一起移除应用"), stage: .ready),
        FeatureDescriptor(id: "privacy", iconName: "lock.shield", title: String(localized: "隐私设备守护"), subtitle: String(localized: "摄像头、麦克风被使用时提醒"), stage: .ready),
        FeatureDescriptor(id: "startup", iconName: "power.circle", title: String(localized: "开机启动项"), subtitle: String(localized: "关掉不需要的后台自启项"), stage: .ready),
        FeatureDescriptor(id: "space_analyze", iconName: "internaldrive", title: String(localized: "磁盘空间分析"), subtitle: String(localized: "看看空间都用在了哪里"), stage: .ready),
        FeatureDescriptor(id: "network_speed", iconName: "speedometer", title: String(localized: "网络测速"), subtitle: String(localized: "测试下载、上传速度和延迟"), stage: .ready),
        FeatureDescriptor(id: "hardware", iconName: "laptopcomputer", title: String(localized: "硬件信息"), subtitle: String(localized: "型号、芯片、内存和电池健康"), stage: .ready),
    ]

    private enum LayoutKey {
        static let sidebarExpanded = "layout.sidebarExpanded"
    }

    private nonisolated static func storedFlag(_ key: String, default fallback: Bool) -> Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? fallback
    }

    private let scanner = JunkScanner()
    private let cleaner = JunkCleaner()
    private var scanTask: Task<Void, Never>?
    private var scanToken = UUID()
    private var cleanTask: Task<Void, Never>?
    private var isGoingBack = false
    /// Result of a clean that finished while the user was on another page; shown the next
    /// time they open Smart Scan.
    private var unseenCleanSummary: CleanSummary?

    init() {
        refreshQuickHealth()
        refreshMenuBarAgentStatus()
    }

    func refreshMenuBarAgentStatus() {
        isMenuBarAgentRunning = NSWorkspace.shared.runningApplications.contains { app in
            guard !app.isTerminated else { return false }
            if app.bundleIdentifier == "com.macbreeze.agent" {
                return true
            }
            return app.executableURL?.lastPathComponent == "MenuBarAgent"
        }
    }

    func launchMenuBarAgent() {
        if isMenuBarAgentRunning { return }
        let fm = FileManager.default
        let bundleURL = Bundle.main.bundleURL

        // Packaged .app bundle: Contents/Library/LoginItems/MenuBarAgent.app
        let loginItemApp = bundleURL
            .appendingPathComponent("Contents/Library/LoginItems/MenuBarAgent.app")
        if fm.fileExists(atPath: loginItemApp.path) {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = false
            NSWorkspace.shared.openApplication(at: loginItemApp, configuration: config) { [weak self] _, _ in
                Task { @MainActor [weak self] in
                    self?.refreshMenuBarAgentStatus()
                }
            }
            return
        }

        // Dev build: sibling executable next to MainApp
        let exeURL = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
        let siblingAgent = exeURL.deletingLastPathComponent().appendingPathComponent("MenuBarAgent")
        if fm.isExecutableFile(atPath: siblingAgent.path) {
            let proc = Process()
            proc.executableURL = siblingAgent
            try? proc.run()
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 400_000_000)
                self?.refreshMenuBarAgentStatus()
            }
            return
        }

        errorBanner = String(localized: "未找到状态栏监控组件（MenuBarAgent），请先通过构建脚本打包或运行 make run-agent。")
    }

    var selectedBytes: UInt64 {
        results.filter(\.isSelected).reduce(0) { $0 &+ bytesToRemove(for: $1) }
    }

    /// What cleaning `result` would free, leaving out the items the user chose to keep.
    func bytesToRemove(for result: RuleScanResult) -> UInt64 {
        let kept = excludedBytes(forRule: result.id)
        return result.totalBytes > kept ? result.totalBytes - kept : 0
    }

    func excludedBytes(forRule ruleID: String) -> UInt64 {
        excludedItems[ruleID]?.values.reduce(0, &+) ?? 0
    }

    func excludedCount(forRule ruleID: String) -> Int {
        excludedItems[ruleID]?.count ?? 0
    }

    var excludedTotalCount: Int {
        results.filter(\.isSelected).reduce(0) { $0 + excludedCount(forRule: $1.id) }
    }

    func isExcluded(path: String, ruleID: String) -> Bool {
        excludedItems[ruleID]?[path] != nil
    }

    /// Keeps (`keep == true`) or again removes one item of a rule's full list.
    func setKept(_ keep: Bool, entry: ScannedEntry, ruleID: String) {
        var items = excludedItems[ruleID] ?? [:]
        if keep {
            items[entry.path] = entry.sizeBytes
        } else {
            items[entry.path] = nil
        }
        excludedItems[ruleID] = items.isEmpty ? nil : items
    }

    func setKept(_ keep: Bool, entries: [ScannedEntry], ruleID: String) {
        var items = excludedItems[ruleID] ?? [:]
        for entry in entries {
            items[entry.path] = keep ? entry.sizeBytes : nil
        }
        excludedItems[ruleID] = items.isEmpty ? nil : items
    }

    var selectedCount: Int {
        results.filter { $0.isSelected && $0.totalBytes > 0 }.count
    }

    var cleanableCount: Int {
        results.filter { $0.totalBytes > 0 }.count
    }

    var cautiousSelectedCount: Int {
        results.filter { $0.isSelected && $0.totalBytes > 0 && $0.rule.riskLevel == .cautious }.count
    }

    var selectedFeature: FeatureDescriptor? {
        guard let id = selectedFeatureID else { return nil }
        return registeredFeatures.first { $0.id == id }
    }

    func refreshQuickHealth() {
        Task.detached(priority: .utility) {
            let disk = DiskMonitor().sampleRootVolume()
            let memory = MemoryMonitor().sample()
            let health = MacQuickHealth(
                diskUsedPercent: disk.usagePercent,
                diskAvailableBytes: disk.availableBytes,
                diskTotalBytes: disk.totalBytes,
                memoryUsedPercent: memory.usagePercent
            )
            await MainActor.run { [weak self] in
                self?.quickHealth = health
            }
        }
    }

    func startScan(category: JunkCategory? = nil) {
        // A new scan would replace the results a running clean is working through; show that
        // clean instead.
        if isCleaning {
            screen = .results
            return
        }
        scanTask?.cancel()
        activeScanCategory = category
        results = []
        excludedItems = [:]
        unseenCleanSummary = nil
        totalFoundBytes = 0
        progressFraction = 0
        completedRulesCount = 0
        totalRulesCount = 0
        currentScanPath = String(localized: "正在加载清理规则库...")
        errorBanner = nil
        screen = .scanning
        isSmartScanRunning = true
        let token = UUID()
        scanToken = token

        scanTask = Task {
            defer {
                if self.scanToken == token {
                    self.isSmartScanRunning = false
                }
            }
            let allRules: [CleanerRule]
            do {
                allRules = try RuleLoader.loadDefaultRules()
            } catch {
                self.errorBanner = String(localized: "规则库加载失败：\(error.localizedDescription)")
                if case .scanning = self.screen {
                    self.screen = .home
                }
                return
            }

            let rules = category.map { cat in allRules.filter { $0.category == cat } } ?? allRules
            self.totalRulesCount = rules.count

            for await update in scanner.scan(rules: rules) {
                if Task.isCancelled { break }
                self.currentScanPath = update.currentPath
                self.totalFoundBytes = update.accumulatedBytes
                self.completedRulesCount = update.completedRules
                self.totalRulesCount = update.totalRules
                self.progressFraction = update.totalRules > 0
                    ? Double(update.completedRules) / Double(update.totalRules)
                    : 1.0
                if let latest = update.latestResult {
                    self.results.append(latest)
                }
            }

            if !Task.isCancelled {
                self.progressFraction = 1.0
                // Only move on to the results if the user is still watching the scan;
                // otherwise they find them the next time they open Smart Scan.
                if case .scanning = self.screen {
                    self.screen = .results
                }
            }
        }
    }

    func cancelScanAndReturnHome() {
        if isSmartScanRunning {
            scanTask?.cancel()
            scanTask = nil
            isSmartScanRunning = false
            scanToken = UUID()
            // Partial results of a cancelled scan must not pass for a finished one.
            results = []
        }
        screen = .home
        refreshQuickHealth()
        refreshMenuBarAgentStatus()
    }

    /// Goes home without stopping anything: a running Smart Scan keeps going in the background.
    func returnHomeKeepingSession() {
        screen = .home
        refreshQuickHealth()
        refreshMenuBarAgentStatus()
    }

    func openSmartScan() {
        if case .scanning = screen { return }
        if let summary = unseenCleanSummary {
            unseenCleanSummary = nil
            screen = .cleaned(summary)
        } else if isSmartScanRunning {
            screen = .scanning
        } else if !results.isEmpty {
            screen = .results
        } else {
            startScan()
        }
    }

    // MARK: - Back navigation

    var canGoBack: Bool {
        !backStack.isEmpty
    }

    /// The sidebar entry a screen belongs to; the steps of Smart Scan count as one page.
    static func routeID(for screen: AppScreen) -> String {
        switch screen {
        case .home: return "home"
        case .scanning, .results, .cleaned: return "smart_scan"
        case .uninstaller: return "uninstaller"
        case .spaceAnalyzer: return "space_analyze"
        case .largeFiles: return "large_file"
        case .startupManager: return "startup"
        case .duplicateFiles: return "duplicate_file"
        case .similarPhotos: return "similar_photo"
        case .privacyGuard: return "privacy"
        case .networkSpeed: return "network_speed"
        case .hardware: return "hardware"
        case .settings: return "settings"
        }
    }

    var currentRouteID: String {
        Self.routeID(for: screen)
    }

    private func recordVisit(from previous: AppScreen) {
        let from = Self.routeID(for: previous)
        guard !isGoingBack, from != currentRouteID else { return }
        if backStack.last != from {
            backStack.append(from)
        }
        if backStack.count > 30 {
            backStack.removeFirst(backStack.count - 30)
        }
    }

    /// Returns to the previous page. Smart Scan is skipped when it has nothing left to show,
    /// so going back never starts a new scan.
    func goBack() {
        while let route = backStack.popLast() {
            if route == currentRouteID { continue }
            if route == "smart_scan", !isSmartScanRunning, results.isEmpty, unseenCleanSummary == nil {
                continue
            }
            isGoingBack = true
            handleDeepLink(route: route)
            isGoingBack = false
            return
        }
    }

    func handleDeepLink(route: String) {
        switch route {
        case "home":
            returnHomeKeepingSession()
        case "smart_scan":
            openSmartScan()
        default:
            _ = openFeature(id: route)
        }
    }

    func openFeature(id: String) -> Bool {
        switch id {
        case "uninstaller":
            screen = .uninstaller
            return true
        case "space_analyze":
            screen = .spaceAnalyzer
            return true
        case "large_file":
            screen = .largeFiles
            return true
        case "startup":
            screen = .startupManager
            return true
        case "duplicate_file":
            screen = .duplicateFiles
            return true
        case "similar_photo":
            screen = .similarPhotos
            return true
        case "privacy":
            screen = .privacyGuard
            return true
        case "network_speed":
            screen = .networkSpeed
            return true
        case "hardware":
            screen = .hardware
            return true
        case "settings":
            screen = .settings
            return true
        default:
            return false
        }
    }

    func toggleRuleSelection(id: String) {
        guard let idx = results.firstIndex(where: { $0.id == id }) else { return }
        guard results[idx].totalBytes > 0 else { return }
        results[idx].isSelected.toggle()
    }

    func selectRecommended() {
        for idx in results.indices {
            results[idx].isSelected = results[idx].rule.riskLevel.defaultSelected && results[idx].totalBytes > 0
        }
    }

    func selectAllCleanable() {
        for idx in results.indices {
            results[idx].isSelected = results[idx].totalBytes > 0
        }
    }

    func deselectAll() {
        for idx in results.indices {
            results[idx].isSelected = false
        }
    }

    func toggleCategorySelection(_ category: JunkCategory) {
        let indices = results.indices.filter {
            results[$0].rule.category == category && results[$0].totalBytes > 0
        }
        guard !indices.isEmpty else { return }
        let allSelected = indices.allSatisfy { results[$0].isSelected }
        for idx in indices {
            results[idx].isSelected = !allSelected
        }
    }

    func startClean() {
        guard !isCleaning, selectedBytes > 0 else { return }
        isCleaning = true
        cleanProgress = CleanProgress(phase: .preparing, completed: 0, total: 0, currentItem: "", freedBytes: 0)
        let snapshot = results
        let excluded = Set(excludedItems.values.flatMap(\.keys))
        let cleaner = self.cleaner
        cleanTask = Task { [weak self] in
            let summary = await cleaner.clean(results: snapshot, excludedPaths: excluded) { [weak self] progress in
                Task { @MainActor [weak self] in
                    self?.applyCleanProgress(progress)
                }
            }
            guard let self else { return }
            self.isCleaning = false
            self.cleanProgress = nil
            self.cleanTask = nil
            self.refreshQuickHealth()
            // The cleaned results are stale either way: the next visit to Smart Scan starts
            // a fresh scan instead of showing them again.
            self.results = []
            self.excludedItems = [:]
            if case .results = self.screen {
                self.screen = .cleaned(summary)
            } else {
                self.unseenCleanSummary = summary
            }
        }
    }

    /// Stops the running clean before its next item. What was already deleted stays deleted.
    func cancelClean() {
        cleanTask?.cancel()
    }

    private func applyCleanProgress(_ progress: CleanProgress) {
        // Updates hop to the main actor one by one and may arrive out of order; never step back.
        guard isCleaning else { return }
        if let current = cleanProgress, current.phase != .preparing, progress.phase == .preparing {
            return
        }
        if let current = cleanProgress, progress.phase == current.phase, progress.completed < current.completed {
            return
        }
        cleanProgress = progress
    }
}
