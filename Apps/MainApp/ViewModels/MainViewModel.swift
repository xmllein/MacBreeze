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
        case .optimal: return "空间充裕"
        case .attention: return "建议整理"
        case .warning: return "空间偏紧"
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
            return "磁盘空间已使用 \(Int(diskUsedPercent.rounded()))%，建议立即扫描并清理可安全释放的系统与应用缓存。"
        case .attention:
            return "当前可用空间 \(ByteFormatter.formatBytes(diskAvailableBytes))，定期体检可清除浏览器与应用临时缓存，保持流畅。"
        case .optimal:
            return "当前可用空间 \(ByteFormatter.formatBytes(diskAvailableBytes))，状态良好。点击下方按钮可随时检测隐藏缓存与日志。"
        }
    }
}

@MainActor
final class MainViewModel: ObservableObject {
    @Published var screen: AppScreen = .home
    @Published var selectedDestination: SidebarDestination = .smartCare
    /// Window layout choices the user made last time; restored on the next launch.
    @Published var isExpandedToolbox: Bool = MainViewModel.storedFlag(LayoutKey.expandedToolbox, default: true) {
        didSet { UserDefaults.standard.set(isExpandedToolbox, forKey: LayoutKey.expandedToolbox) }
    }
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
    @Published var errorBanner: String?
    @Published var quickHealth: MacQuickHealth?
    @Published var selectedFeatureID: String?
    @Published var activeScanCategory: JunkCategory?
    @Published var isMenuBarAgentRunning: Bool = false
    /// True while a Smart Scan is in progress, whichever screen is showing: the scan keeps
    /// running when the user moves to another tool.
    @Published private(set) var isSmartScanRunning: Bool = false

    let registeredFeatures: [FeatureDescriptor] = [
        FeatureDescriptor(id: "large_file", iconName: "folder.badge.gearshape", title: "大文件清理", subtitle: "查找 50MB 以上闲置大文件", stage: .ready),
        FeatureDescriptor(id: "duplicate_file", iconName: "square.on.square", title: "重复文件清理", subtitle: "精准比对内容相同的文件", stage: .ready),
        FeatureDescriptor(id: "similar_photo", iconName: "photo.on.rectangle.angled", title: "相似照片清理", subtitle: "离线感知哈希，智能筛选连拍", stage: .ready),
        FeatureDescriptor(id: "uninstaller", iconName: "trash", title: "应用卸载", subtitle: "强力移除应用及废纸篓残留", stage: .ready),
        FeatureDescriptor(id: "privacy", iconName: "lock.shield", title: "隐私设备守护", subtitle: "实时监测摄像头、麦克风与录屏", stage: .ready),
        FeatureDescriptor(id: "startup", iconName: "power.circle", title: "开机启动项管理", subtitle: "快速禁用开机自启应用", stage: .ready),
        FeatureDescriptor(id: "space_analyze", iconName: "internaldrive", title: "磁盘空间分析", subtitle: "深度透视存储空间分布", stage: .ready),
        FeatureDescriptor(id: "network_speed", iconName: "speedometer", title: "网络测速", subtitle: "实时测试下载、上传与延迟抖动", stage: .ready),
    ]

    private enum LayoutKey {
        static let expandedToolbox = "layout.homeToolboxExpanded"
        static let sidebarExpanded = "layout.sidebarExpanded"
    }

    private nonisolated static func storedFlag(_ key: String, default fallback: Bool) -> Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? fallback
    }

    private let scanner = JunkScanner()
    private let cleaner = JunkCleaner()
    private var scanTask: Task<Void, Never>?
    private var scanToken = UUID()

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

        errorBanner = "未找到状态栏监控组件（MenuBarAgent），请先通过构建脚本打包或运行 make run-agent。"
    }

    var selectedBytes: UInt64 {
        results.filter(\.isSelected).reduce(0) { $0 + $1.totalBytes }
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
        scanTask?.cancel()
        activeScanCategory = category
        results = []
        totalFoundBytes = 0
        progressFraction = 0
        completedRulesCount = 0
        totalRulesCount = 0
        currentScanPath = "正在加载清理规则库..."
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
                self.errorBanner = "规则库加载失败：\(error.localizedDescription)"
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
        if isSmartScanRunning {
            screen = .scanning
        } else if !results.isEmpty {
            screen = .results
        } else {
            startScan()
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
        let snapshot = results
        Task {
            let summary = await cleaner.clean(results: snapshot)
            self.isCleaning = false
            self.refreshQuickHealth()
            // The cleaned results are stale either way: the next visit to Smart Scan starts
            // a fresh scan instead of showing them again.
            self.results = []
            if case .results = self.screen {
                self.screen = .cleaned(summary)
            }
        }
    }
}
