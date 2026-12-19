import AppKit
import CoreKit
import DesignKit
import SwiftUI
import UninstallerKit

enum AppSortOrder: String, CaseIterable, Identifiable {
    case name
    case size
    case leastUsed

    var id: Self { self }

    var title: String {
        switch self {
        case .name: return String(localized: "按名称")
        case .size: return String(localized: "按大小")
        case .leastUsed: return String(localized: "闲置优先")
        }
    }
}

/// How the uninstaller talks about apps that are installed but hardly used.
enum AppUsageWording {
    /// "3 个月" / "3 months": the time since `date`, in its largest whole unit.
    static func duration(since date: Date, now: Date = Date()) -> String {
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .full
        formatter.maximumUnitCount = 1
        formatter.allowedUnits = [.year, .month, .weekOfMonth, .day]
        return formatter.string(from: date, to: max(date, now)) ?? ""
    }

    /// The short label shown next to an idle app in the list and in its header.
    static func shortLabel(for status: AppUsageStatus) -> String? {
        switch status {
        case .neverOpened:
            return String(localized: "从未打开")
        case .dormant(let lastUsed):
            return String(localized: "闲置 \(duration(since: lastUsed))")
        case .recentlyInstalled, .active, .unknown:
            return nil
        }
    }
}

@MainActor
final class UninstallerViewModel: ObservableObject {
    @Published var apps: [InstalledApp] = []
    /// Apps whose size has been measured. The list shows right away and sizes fill in.
    @Published var sizedAppIDs: Set<String> = []
    @Published var sortOrder: AppSortOrder = .name
    /// How much each app is used, keyed by app id. Empty, or all unknown, when macOS keeps no
    /// usable record (Spotlight off), so no app is ever wrongly called unused.
    @Published var usageByID: [String: AppUsageStatus] = [:]
    /// Lists only the apps that are installed but hardly used.
    @Published var showIdleOnly = false
    @Published var searchText: String = ""
    @Published var selectedAppID: String?
    @Published var leftovers: [AppLeftoverItem] = []
    @Published var trashedAlerts: [TrashedAppAlert] = []
    @Published var isLoadingApps = false
    @Published var isScanningLeftovers = false
    @Published var isUninstalling = false
    @Published var bannerMessage: String?
    @Published var bannerKind: StatusBannerKind = .success
    /// The last uninstall moved to the Trash, offered back on the banner.
    @Published var trashUndo: TrashUndoOffer?
    @Published private(set) var isRestoring = false

    private let appScanner = InstalledAppScanner()
    private let leftoverScanner = AppLeftoverScanner()
    private let uninstaller = AppUninstaller()
    private let trashWatcher = TrashAppWatcher()
    private var leftoverTask: Task<Void, Never>?
    private var sizingTask: Task<Void, Never>?

    var trimmedSearchText: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func usage(of app: InstalledApp) -> AppUsageStatus {
        usageByID[app.id] ?? .unknown
    }

    /// Apps installed for a while and never opened, or not opened for months.
    var idleApps: [InstalledApp] {
        apps.filter { usage(of: $0).isIdle }
    }

    var isIdleFilterActive: Bool {
        showIdleOnly && !idleApps.isEmpty
    }

    /// Whether every idle app has been measured, so their total can be stated.
    var idleAppsAreSized: Bool {
        idleApps.allSatisfy { sizedAppIDs.contains($0.id) }
    }

    var idleAppsBytes: UInt64 {
        idleApps.reduce(0) { $0 &+ $1.bundleSizeBytes }
    }

    /// Never opened first (longest installed first), then the longest unused, then the rest.
    private func leastUsedRank(_ app: InstalledApp) -> (rank: Int, date: Date) {
        switch usage(of: app) {
        case .neverOpened(let installedOn): return (0, installedOn)
        case .dormant(let lastUsed): return (1, lastUsed)
        case .active: return (2, app.lastUsedDate ?? .distantFuture)
        case .recentlyInstalled: return (3, app.dateAdded ?? .distantFuture)
        case .unknown: return (4, .distantFuture)
        }
    }

    var filteredApps: [InstalledApp] {
        let query = trimmedSearchText
        let pool = isIdleFilterActive ? idleApps : apps
        let matching = query.isEmpty ? pool : pool.filter {
            $0.name.localizedCaseInsensitiveContains(query)
                || ($0.bundleIdentifier?.localizedCaseInsensitiveContains(query) ?? false)
        }
        switch sortOrder {
        case .name:
            return matching.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .leastUsed:
            return matching.sorted { lhs, rhs in
                let left = leastUsedRank(lhs)
                let right = leastUsedRank(rhs)
                if left.rank != right.rank { return left.rank < right.rank }
                if left.date != right.date { return left.date < right.date }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
        case .size:
            // Apps not measured yet go last, so the list does not jump as sizes arrive.
            return matching.sorted { lhs, rhs in
                let lhsSized = sizedAppIDs.contains(lhs.id)
                let rhsSized = sizedAppIDs.contains(rhs.id)
                if lhsSized != rhsSized { return lhsSized }
                if lhs.bundleSizeBytes != rhs.bundleSizeBytes { return lhs.bundleSizeBytes > rhs.bundleSizeBytes }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
        }
    }

    var isSizingApps: Bool {
        apps.contains { !sizedAppIDs.contains($0.id) }
    }

    func isSized(_ app: InstalledApp) -> Bool {
        sizedAppIDs.contains(app.id)
    }

    var selectedAppIsSized: Bool {
        guard let app = selectedApp else { return false }
        return isSized(app)
    }

    var selectedApp: InstalledApp? {
        guard let id = selectedAppID else { return nil }
        return apps.first { $0.id == id }
    }

    var selectedLeftoverBytes: UInt64 {
        leftovers.filter(\.isSelected).reduce(0) { $0 &+ $1.sizeBytes }
    }

    var totalUninstallBytes: UInt64 {
        (selectedApp?.bundleSizeBytes ?? 0) &+ selectedLeftoverBytes
    }

    func onAppear() {
        if apps.isEmpty {
            loadApps()
        }
        refreshTrashedAlerts()
        startTrashWatcherIfNeeded()
    }

    func loadApps() {
        guard !isLoadingApps else { return }
        isLoadingApps = true
        sizingTask?.cancel()
        Task {
            let listed = await appScanner.listInstalledApps()
            self.apps = listed
            self.usageByID = AppUsageClassifier.statuses(for: listed)
            if !self.usageByID.values.contains(where: \.isIdle) {
                self.showIdleOnly = false
            }
            self.sizedAppIDs = []
            self.isLoadingApps = false
            // Nothing is preselected: the user picks the app to uninstall themselves.
            if let id = self.selectedAppID, !listed.contains(where: { $0.id == id }) {
                self.clearSelection()
            }
            self.measureSizes(of: listed)
        }
    }

    /// Measures app sizes in the background, a few at a time, and fills each one in as it
    /// is known. Large apps such as Xcode take seconds each, so the list does not wait for them.
    private func measureSizes(of listed: [InstalledApp]) {
        sizingTask?.cancel()
        let paths = listed.map(\.bundlePath)
        guard !paths.isEmpty else { return }
        sizingTask = Task.detached(priority: .utility) {
            await withTaskGroup(of: (path: String, bytes: UInt64).self) { group in
                var nextIndex = 0
                while nextIndex < min(4, paths.count) {
                    let path = paths[nextIndex]
                    group.addTask { (path: path, bytes: InstalledAppScanner.bundleSize(at: path)) }
                    nextIndex += 1
                }
                while let result = await group.next() {
                    if Task.isCancelled {
                        group.cancelAll()
                        return
                    }
                    await MainActor.run { [weak self] in
                        self?.applyBundleSize(result.bytes, toAppAt: result.path)
                    }
                    if nextIndex < paths.count {
                        let path = paths[nextIndex]
                        group.addTask { (path: path, bytes: InstalledAppScanner.bundleSize(at: path)) }
                        nextIndex += 1
                    }
                }
            }
        }
    }

    private func applyBundleSize(_ bytes: UInt64, toAppAt path: String) {
        guard let index = apps.firstIndex(where: { $0.id == path }) else { return }
        apps[index] = apps[index].withBundleSize(bytes)
        sizedAppIDs.insert(path)
    }

    func clearSelection() {
        leftoverTask?.cancel()
        selectedAppID = nil
        leftovers = []
        isScanningLeftovers = false
    }

    /// Live check at the moment of asking, since `InstalledApp.isRunning` is a scan-time snapshot.
    var selectedAppIsRunning: Bool {
        guard let app = selectedApp else { return false }
        return !Self.runningInstances(of: app).isEmpty
    }

    private static func runningInstances(of app: InstalledApp) -> [NSRunningApplication] {
        let bundlePath = URL(fileURLWithPath: app.bundlePath).standardizedFileURL.path
        return NSWorkspace.shared.runningApplications.filter { running in
            !running.isTerminated && running.bundleURL?.standardizedFileURL.path == bundlePath
        }
    }

    /// Asks every running instance of `app` to quit and waits up to `timeout` seconds.
    /// Returns true once none is left running.
    private static func quitRunningInstances(of app: InstalledApp, timeout: TimeInterval = 8) async -> Bool {
        let instances = runningInstances(of: app)
        guard !instances.isEmpty else { return true }
        for instance in instances {
            instance.terminate()
        }
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if instances.allSatisfy(\.isTerminated) {
                return true
            }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        return instances.allSatisfy(\.isTerminated)
    }

    func selectApp(_ app: InstalledApp) {
        selectedAppID = app.id
        leftoverTask?.cancel()
        isScanningLeftovers = true
        leftovers = []
        let scanner = leftoverScanner
        leftoverTask = Task.detached(priority: .userInitiated) {
            let found = scanner.scanLeftovers(appName: app.name, bundleIdentifier: app.bundleIdentifier)
            if Task.isCancelled { return }
            await MainActor.run { [weak self] in
                guard let self, self.selectedAppID == app.id else { return }
                self.leftovers = found
                self.isScanningLeftovers = false
            }
        }
    }

    func toggleLeftover(id: String) {
        guard let idx = leftovers.firstIndex(where: { $0.id == id }) else { return }
        leftovers[idx].isSelected.toggle()
    }

    func uninstallSelectedApp() {
        guard let app = selectedApp, !isUninstalling else { return }
        isUninstalling = true
        let items = leftovers
        Task {
            guard await Self.quitRunningInstances(of: app) else {
                self.isUninstalling = false
                self.bannerKind = .warning
                self.bannerMessage = String(localized: "「\(app.name)」仍在运行，未能退出，已取消卸载。请先手动退出该应用后再试。")
                return
            }
            let summary = await uninstaller.uninstall(
                appName: app.name,
                bundlePath: app.bundlePath,
                bundleIdentifier: app.bundleIdentifier,
                leftovers: items,
                moveToTrash: true
            )
            self.isUninstalling = false
            let bundleFailed = summary.failedPaths.contains(app.bundlePath)
            let message: String
            if summary.failedPaths.isEmpty {
                self.bannerKind = .success
                message = String(localized: "已将「\(summary.appName)」及 \(max(0, summary.removedCount - 1)) 项残留移至废纸篓，共释放 \(ByteFormatter.formatBytes(summary.freedBytes))")
            } else if bundleFailed {
                self.bannerKind = .warning
                message = String(localized: "「\(summary.appName)」卸载未完全成功（\(summary.failedPaths.count) 项需要管理员权限或被系统保护）")
            } else {
                self.bannerKind = .warning
                message = String(localized: "已移除「\(summary.appName)」本体，另有 \(summary.failedPaths.count) 项受保护残留未能移至废纸篓")
            }
            self.trashUndo = TrashUndoOffer.make(items: summary.trashedItems, message: message)
            self.bannerMessage = message

            if !bundleFailed {
                self.apps.removeAll { $0.id == app.id }
                // Do not jump to another app: a second click on "uninstall" must never hit
                // an app the user did not pick.
                self.clearSelection()
            }
        }
    }

    func dismissTrashedAlert(_ alert: TrashedAppAlert) {
        trashedAlerts.removeAll { $0.id == alert.id }
    }

    func refreshTrashedAlerts() {
        let watcher = trashWatcher
        Task.detached(priority: .utility) {
            let alerts = watcher.scanExistingTrashedApps()
            await MainActor.run { [weak self] in
                self?.trashedAlerts = alerts
            }
        }
    }

    func cleanTrashedAlert(_ alert: TrashedAppAlert) {
        guard !isUninstalling else { return }
        isUninstalling = true
        Task {
            let summary = await uninstaller.uninstall(
                appName: alert.appName,
                bundlePath: nil,
                bundleIdentifier: alert.bundleIdentifier,
                leftovers: alert.leftovers,
                moveToTrash: true
            )
            self.isUninstalling = false
            self.trashedAlerts.removeAll { $0.id == alert.id }
            self.bannerKind = summary.failedPaths.isEmpty ? .success : .warning
            let message = summary.failedPaths.isEmpty
                ? String(localized: "已清理废纸篓应用「\(summary.appName)」的 \(summary.removedCount) 项残留（\(ByteFormatter.formatBytes(summary.freedBytes))）")
                : String(localized: "已清理 \(summary.removedCount) 项残留，另有 \(summary.failedPaths.count) 项受系统保护未能清理")
            self.trashUndo = TrashUndoOffer.make(items: summary.trashedItems, message: message)
            self.bannerMessage = message
        }
    }

    /// Puts the last uninstalled app and its leftovers back, then lists the apps again. Items
    /// the privileged helper removed were deleted outright and cannot come back.
    func undoLastTrash() {
        guard let offer = trashUndo, !isRestoring else { return }
        isRestoring = true
        let trashed = offer.items
        Task.detached(priority: .userInitiated) {
            let result = TrashRestorer.restore(trashed)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.trashUndo = nil
                self.isRestoring = false
                let banner = TrashUndoOffer.restoreBanner(result)
                self.bannerKind = banner.kind
                self.bannerMessage = banner.message
                self.loadApps()
                self.refreshTrashedAlerts()
            }
        }
    }

    /// Watches the Trash for as long as the main window is open (this view model lives with it),
    /// not only while this page is showing. The menu bar agent watches when the window is closed.
    private var isTrashWatcherStarted = false

    private func startTrashWatcherIfNeeded() {
        guard !isTrashWatcherStarted else { return }
        isTrashWatcherStarted = true
        trashWatcher.start { [weak self] alert in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if !self.trashedAlerts.contains(where: { $0.id == alert.id }) {
                    self.trashedAlerts.insert(alert, at: 0)
                }
            }
        }
    }
}

struct UninstallerView: View {
    @ObservedObject var viewModel: UninstallerViewModel
    @State private var showUninstallConfirm = false
    @State private var pendingTrashedAlert: TrashedAppAlert?
    @State private var hoveredAppID: String?
    @State private var hoveredLeftoverID: String?
    @ObservedObject private var keyboard = ListKeyboardNavigator.shared

    var body: some View {
        VStack(spacing: 0) {
            topHeader
            Divider().opacity(0.6)

            if let msg = viewModel.bannerMessage {
                InlineStatusBanner(
                    message: msg,
                    kind: viewModel.bannerKind,
                    autoDismissSeconds: 8,
                    actions: TrashUndoOffer.bannerActions(
                        for: viewModel.trashUndo,
                        message: msg,
                        isRestoring: viewModel.isRestoring,
                        onUndo: { viewModel.undoLastTrash() }
                    ),
                    onDismiss: { viewModel.bannerMessage = nil }
                )
            }

            if let alert = viewModel.trashedAlerts.first {
                trashedResidualStrip(alert)
            }

            HStack(spacing: 0) {
                appListPane
                    .frame(width: 280)
                Divider().opacity(0.6)
                detailPane
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onAppear { viewModel.onAppear() }
        .confirmationDialog(
            "确认卸载「\(viewModel.selectedApp?.name ?? "")」？",
            isPresented: $showUninstallConfirm,
            titleVisibility: .visible
        ) {
            Button(
                viewModel.selectedAppIsRunning ? "退出应用并移至废纸篓" : "移至废纸篓（可恢复）",
                role: .destructive
            ) {
                viewModel.uninstallSelectedApp()
            }
            Button("取消", role: .cancel) {}
        } message: {
            if viewModel.selectedAppIsRunning {
                Text("「\(viewModel.selectedApp?.name ?? "")」正在运行，卸载前会先请求它退出，未保存的内容可能需要你在该应用里确认。应用本体及已勾选的关联残留将移至废纸篓\(uninstallSizeClause)，可以从废纸篓恢复。")
            } else {
                Text("应用本体及已勾选的关联残留将移至废纸篓\(uninstallSizeClause)，可以从废纸篓恢复。")
            }
        }
    }

    /// "，共 1.2 GB" once the app's size is known; empty while it is still being measured,
    /// so the confirmation never states a total that leaves the app out.
    private var uninstallSizeClause: String {
        viewModel.selectedAppIsSized ? String(localized: "，共 \(ByteFormatter.formatBytes(viewModel.totalUninstallBytes))") : ""
    }

    private var topHeader: some View {
        ModuleHeaderView(
            title: String(localized: "应用卸载"),
            subtitle: String(localized: "连同应用留下的设置、缓存和数据一起移到废纸篓")
        ) {
            Button {
                viewModel.loadApps()
                viewModel.refreshTrashedAlerts()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.app(.body, weight: .medium))
                    .padding(6)
            }
            .buttonStyle(AppleSecondaryButtonStyle())
            .help("重新扫描应用与废纸篓")
            .accessibilityLabel("重新扫描应用与废纸篓")
        }
    }

    private func trashedResidualStrip(_ alert: TrashedAppAlert) -> some View {
        let extraCount = max(0, viewModel.trashedAlerts.count - 1)
        return HStack(spacing: 10) {
            Image(systemName: "trash.circle.fill")
                .font(.app(.title))
                .foregroundColor(.orange)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text("「\(alert.appName)」已移入废纸篓，但还留下了一些文件")
                        .font(.app(.body, weight: .semibold))
                        .lineLimit(1)
                    if extraCount > 0 {
                        ApplePillBadge(text: String(localized: "另有 \(extraCount) 个应用"), tint: .orange)
                    }
                }
                Text("发现 \(alert.leftovers.count) 项关联残留文件，共 \(ByteFormatter.formatBytes(alert.totalLeftoverBytes))")
                    .font(.app(.caption))
                    .foregroundColor(.secondary)
            }
            Spacer()
            Button {
                pendingTrashedAlert = alert
            } label: {
                Text(viewModel.isUninstalling ? "清理中…" : "清理残留…")
                    .font(.app(.caption, weight: .semibold))
            }
            .buttonStyle(ApplePrimaryButtonStyle(
                gradient: LinearGradient(colors: [.orange, .orange.opacity(0.85)], startPoint: .top, endPoint: .bottom),
                horizontalPadding: 12,
                verticalPadding: 5
            ))
            .disabled(viewModel.isUninstalling)

            Button {
                viewModel.dismissTrashedAlert(alert)
            } label: {
                Image(systemName: "xmark")
                    .font(.app(.caption2, weight: .semibold))
                    .foregroundColor(.secondary)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("忽略本次提醒")
            .accessibilityLabel("忽略本次提醒")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .confirmationDialog(
            "清理「\(pendingTrashedAlert?.appName ?? "")」留下的文件？",
            isPresented: Binding(
                get: { pendingTrashedAlert != nil },
                set: { if !$0 { pendingTrashedAlert = nil } }
            ),
            titleVisibility: .visible,
            presenting: pendingTrashedAlert
        ) { pending in
            Button("移至废纸篓（可恢复）", role: .destructive) {
                viewModel.cleanTrashedAlert(pending)
            }
            Button("取消", role: .cancel) {}
        } message: { pending in
            Text("这个应用已在废纸篓里。它留下的 \(pending.leftovers.count) 项设置、缓存和数据（共 \(ByteFormatter.formatBytes(pending.totalLeftoverBytes))）将移至废纸篓，可以从废纸篓恢复。")
        }
        .background(Color.orange.opacity(0.11))
        .overlay(
            Rectangle().fill(Color.orange.opacity(0.22)).frame(height: 0.75),
            alignment: .bottom
        )
    }

    private var appListPane: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.app(.caption))
                    .foregroundColor(.secondary)
                TextField("搜索已安装应用...", text: $viewModel.searchText)
                    .textFieldStyle(.plain)
                    .font(.app(.body))
                if !viewModel.searchText.isEmpty {
                    Button {
                        viewModel.searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.app(.caption))
                            .foregroundColor(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(0.05))
            )
            .padding(.horizontal, 10)
            .padding(.top, 10)
            .padding(.bottom, 6)

            listToolbar

            if !viewModel.isLoadingApps, !viewModel.idleApps.isEmpty {
                idleSuggestionCard
            }

            if viewModel.isLoadingApps {
                Spacer()
                ProgressView("正在查找已安装的应用…")
                    .controlSize(.small)
                    .font(.app(.body))
                Spacer()
            } else if viewModel.apps.isEmpty {
                listEmptyState(
                    title: String(localized: "没有找到可卸载的应用"),
                    detail: String(localized: "这里列出「应用程序」文件夹里的第三方应用，Apple 自带的应用不在其中。")
                )
            } else if viewModel.filteredApps.isEmpty {
                listEmptyState(
                    title: String(localized: "没有名称包含「\(viewModel.trimmedSearchText)」的应用"),
                    detail: String(localized: "可以试试应用的英文名或开发者名称。")
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: 3) {
                        ForEach(viewModel.filteredApps) { app in
                            appRow(app)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 10)
                }
            }
        }
        .background(Color(nsColor: .underPageBackgroundColor).opacity(0.35))
    }

    private var listToolbar: some View {
        HStack(spacing: 6) {
            Picker("排序", selection: $viewModel.sortOrder) {
                ForEach(AppSortOrder.allCases) { order in
                    Text(order.title).tag(order)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .fixedSize()
            .controlSize(.small)
            .help("列表排序方式")

            Spacer(minLength: 4)

            if viewModel.isSizingApps && !viewModel.isLoadingApps {
                ProgressView()
                    .controlSize(.mini)
                Text("正在计算大小")
                    .font(.app(.caption))
                    .foregroundColor(.secondary)
            } else if !viewModel.apps.isEmpty {
                Text("\(viewModel.apps.count) 个应用")
                    .font(.app(.caption))
                    .foregroundColor(.secondary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 6)
    }

    /// Points out apps that were installed but hardly used, with what removing them would free.
    private var idleSuggestionCard: some View {
        let count = viewModel.idleApps.count
        return HStack(alignment: .top, spacing: 8) {
            Image(systemName: "moon.zzz.fill")
                .font(.app(.body))
                .foregroundColor(.orange)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 3) {
                Text("有 \(count) 个应用装了却很少用")
                    .font(.app(.caption, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Group {
                    if viewModel.idleAppsAreSized {
                        Text("一共占用 \(ByteFormatter.formatBytes(viewModel.idleAppsBytes))，用不上的可以卸掉腾出空间")
                    } else {
                        Text("正在统计它们占用的空间…")
                    }
                }
                .font(.app(.caption2))
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)

                Button {
                    viewModel.showIdleOnly.toggle()
                    if viewModel.showIdleOnly {
                        viewModel.sortOrder = .leastUsed
                    }
                } label: {
                    Text(viewModel.isIdleFilterActive ? "显示全部应用" : "只看这些应用")
                        .font(.app(.caption2, weight: .semibold))
                }
                .buttonStyle(.link)
                .padding(.top, 1)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.orange.opacity(0.09))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .stroke(Color.orange.opacity(0.2), lineWidth: 0.75)
        )
        .padding(.horizontal, 10)
        .padding(.bottom, 6)
        .help("装了 7 天以上一次都没打开过，或者 90 天以上没打开过的应用。依据是 macOS 记录的打开时间。")
    }

    private func listEmptyState(title: String, detail: String) -> some View {
        VStack(spacing: 6) {
            Spacer()
            Text(title)
                .font(.app(.body, weight: .medium))
                .multilineTextAlignment(.center)
            Text(detail)
                .font(.app(.caption))
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
        }
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity)
    }

    private func appRow(_ app: InstalledApp) -> some View {
        let isSelected = viewModel.selectedAppID == app.id
        let isHovered = hoveredAppID == app.id
        return Button {
            viewModel.selectApp(app)
        } label: {
            HStack(spacing: 10) {
                Image(nsImage: DownsampledAppIconCache.shared.icon(forFile: app.bundlePath, pointSize: 28))
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 28, height: 28)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(app.name)
                            .font(.app(.body, weight: .medium))
                            .foregroundColor(.primary)
                            .lineLimit(1)
                        if app.isRunning {
                            Circle()
                                .fill(Color.green)
                                .frame(width: 5.5, height: 5.5)
                                .help("正在运行")
                        }
                    }
                    HStack(spacing: 4) {
                        Text(viewModel.isSized(app) ? ByteFormatter.formatBytes(app.bundleSizeBytes) : String(localized: "正在计算…"))
                            .font(.app(.caption, design: .rounded))
                            .monospacedDigit()
                            .foregroundColor(.secondary)
                        if let label = AppUsageWording.shortLabel(for: viewModel.usage(of: app)) {
                            Text("·")
                                .font(.app(.caption))
                                .foregroundColor(.secondary)
                            Text(label)
                                .font(.app(.caption, weight: .medium))
                                .foregroundColor(.orange)
                                .lineLimit(1)
                        }
                    }
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isSelected ? Color.accentColor.opacity(0.15) : (isHovered ? Color.primary.opacity(0.05) : Color.clear))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            hoveredAppID = hovering ? app.id : (hoveredAppID == app.id ? nil : hoveredAppID)
        }
    }

    private var detailPane: some View {
        Group {
            if let app = viewModel.selectedApp {
                VStack(spacing: 0) {
                    // App Header
                    HStack(spacing: 14) {
                        Image(nsImage: DownsampledAppIconCache.shared.icon(forFile: app.bundlePath, pointSize: 48))
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 48, height: 48)

                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 8) {
                                Text(app.name)
                                    .font(.app(.headline, weight: .semibold))
                                if let ver = app.version {
                                    ApplePillBadge(text: "v\(ver)", tint: .secondary)
                                }
                                if app.isRunning {
                                    ApplePillBadge(text: String(localized: "运行中"), tint: .green)
                                }
                                if let label = AppUsageWording.shortLabel(for: viewModel.usage(of: app)) {
                                    ApplePillBadge(text: label, tint: .orange)
                                }
                            }
                            Text(app.bundleIdentifier ?? app.bundlePath)
                                .font(.app(.caption))
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                        }

                        Spacer()

                        Button {
                            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: app.bundlePath)])
                        } label: {
                            Image(systemName: "folder")
                                .font(.app(.body))
                                .padding(7)
                        }
                        .buttonStyle(AppleSecondaryButtonStyle())
                        .help("在访达中显示")
                        .accessibilityLabel("在访达中显示")
                    }
                    .padding(16)

                    Divider().opacity(0.5)

                    // Leftover List
                    if viewModel.isScanningLeftovers {
                        Spacer()
                        ProgressView("正在查找这个应用留下的设置、缓存和数据…")
                            .controlSize(.small)
                            .font(.app(.body))
                        Spacer()
                    } else {
                        ScrollViewReader { proxy in
                            ScrollView {
                                VStack(alignment: .leading, spacing: 8) {
                                    usageHintCard(for: app)

                                    // App bundle row (always included)
                                    HStack(spacing: 10) {
                                        // The app itself is always removed; shown checked and locked.
                                        RemovalCheckbox(name: "\(app.name).app", isSelected: true, isDisabled: true) {}
                                        Image(nsImage: DownsampledAppIconCache.shared.icon(forFile: app.bundlePath, pointSize: 18))
                                            .resizable()
                                            .interpolation(.high)
                                            .aspectRatio(contentMode: .fit)
                                            .frame(width: 18, height: 18)
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text("\(app.name).app（应用本体）")
                                                .font(.app(.body, weight: .medium))
                                            Text(app.bundlePath)
                                                .font(.app(.caption2))
                                                .foregroundColor(.secondary)
                                                .lineLimit(1)
                                        }
                                        Spacer()
                                        Text(viewModel.isSized(app) ? ByteFormatter.formatBytes(app.bundleSizeBytes) : String(localized: "正在计算…"))
                                            .font(.app(.body, weight: .semibold, design: .rounded))
                                            .monospacedDigit()
                                    }
                                    .padding(10)
                                    .background(
                                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                                            .fill(Color.primary.opacity(0.035))
                                    )

                                    HStack {
                                        Text("关联残留文件（\(viewModel.leftovers.count) 项）")
                                            .font(.app(.body, weight: .semibold))
                                            .foregroundColor(.secondary)
                                        Spacer()
                                        Text("已选残留 \(ByteFormatter.formatBytes(viewModel.selectedLeftoverBytes))")
                                            .font(.app(.caption, design: .rounded))
                                            .monospacedDigit()
                                            .foregroundColor(.secondary)
                                    }
                                    .padding(.top, 6)

                                    if viewModel.leftovers.isEmpty {
                                        Text("未检测到该应用的独立残留文件，可直接卸载本体。")
                                            .font(.app(.body))
                                            .foregroundColor(.secondary)
                                            .padding(.vertical, 12)
                                    } else {
                                        ForEach(viewModel.leftovers) { item in
                                            leftoverRow(item)
                                                .id(item.path)
                                        }
                                    }
                                }
                                .padding(16)
                            }
                            .scrollsToKeyboardHighlight(proxy, highlightedPath: keyboard.highlightedPath)
                        }
                        .keyboardNavigableList(
                            id: "uninstaller_leftovers",
                            rowPaths: viewModel.leftovers.map(\.path),
                            onReturn: { path in viewModel.toggleLeftover(id: path) }
                        )
                    }

                    Divider().opacity(0.5)

                    // Bottom Action Bar
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(viewModel.selectedAppIsSized ? "预计释放 \(ByteFormatter.formatBytes(viewModel.totalUninstallBytes))" : "正在计算应用大小…")
                                .font(.app(.callout, weight: .bold, design: .rounded))
                                .monospacedDigit()
                            Text("默认安全移至废纸篓，随时可还原")
                                .font(.app(.caption2))
                                .foregroundColor(.secondary)
                        }

                        Spacer()

                        Button {
                            showUninstallConfirm = true
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "trash")
                                    .font(.app(.body, weight: .semibold))
                                Text(viewModel.isUninstalling ? "正在卸载..." : "卸载")
                                    .font(.app(.callout, weight: .semibold))
                            }
                            .padding(.horizontal, 18)
                            .padding(.vertical, 8)
                        }
                        .buttonStyle(ApplePrimaryButtonStyle(
                            gradient: ApplePalette.gradient(for: "uninstaller"),
                            isDisabled: viewModel.isUninstalling
                        ))
                        .disabled(viewModel.isUninstalling)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                }
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "app.dashed")
                        .font(.system(size: 34))
                        .foregroundColor(.secondary.opacity(0.6))
                    Text("请在左侧选择要卸载的应用")
                        .font(.app(.callout))
                        .foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    /// For an app that is installed but hardly used: how long it has gone unused and what
    /// uninstalling it would free, so the user can decide with the facts in front of them.
    @ViewBuilder
    private func usageHintCard(for app: InstalledApp) -> some View {
        switch viewModel.usage(of: app) {
        case .neverOpened(let installedOn):
            usageHint(
                icon: "moon.zzz.fill",
                title: String(localized: "装了\(AppUsageWording.duration(since: installedOn))，一次都没打开过"),
                detail: nil
            )
        case .dormant(let lastUsed):
            usageHint(
                icon: "hourglass",
                title: String(localized: "已经\(AppUsageWording.duration(since: lastUsed))没打开过了"),
                detail: String(localized: "上次打开是在 \(lastUsed.formatted(date: .long, time: .omitted))。")
            )
        case .recentlyInstalled, .active, .unknown:
            EmptyView()
        }
    }

    private func usageHint(icon: String, title: String, detail: String?) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.app(.headline))
                .foregroundColor(.orange)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.app(.body, weight: .semibold))
                if let detail {
                    Text(detail)
                        .font(.app(.caption))
                        .foregroundColor(.secondary)
                }
                Group {
                    if viewModel.selectedAppIsSized && !viewModel.isScanningLeftovers {
                        Text("如果已经用不上了，卸载它可以腾出 \(ByteFormatter.formatBytes(viewModel.totalUninstallBytes))。")
                    } else {
                        Text("如果已经用不上了，可以放心卸载，之后也能从废纸篓找回。")
                    }
                }
                .font(.app(.caption))
                .foregroundColor(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.orange.opacity(0.09))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .stroke(Color.orange.opacity(0.2), lineWidth: 0.75)
        )
        .help("依据是 macOS 记录的应用打开时间，仅供参考。")
    }

    private func leftoverRow(_ item: AppLeftoverItem) -> some View {
        let isHovered = hoveredLeftoverID == item.id
        return HStack(spacing: 10) {
            RemovalCheckbox(name: item.name, isSelected: item.isSelected) {
                viewModel.toggleLeftover(id: item.id)
            }

            Image(systemName: item.kind.iconName)
                .font(.app(.body))
                .foregroundColor(.secondary)
                .frame(width: 18)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(item.name)
                        .font(.app(.body, weight: .medium))
                        .lineLimit(1)
                    ApplePillBadge(text: item.kind.displayName, tint: .secondary)
                    if item.requiresPrivileged {
                        ApplePillBadge(text: String(localized: "系统级"), tint: .orange)
                    }
                }
                Text(item.path)
                    .font(.app(.caption2))
                    .foregroundColor(.secondary.opacity(0.85))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 6)

            Text(ByteFormatter.formatBytes(item.sizeBytes))
                .font(.app(.caption, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundColor(.secondary)

            Button {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)])
            } label: {
                Image(systemName: "magnifyingglass")
                    .font(.app(.caption))
                    .foregroundColor(.secondary)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("在访达中显示")
            .accessibilityLabel("在访达中显示")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isHovered ? Color.primary.opacity(0.055) : Color.primary.opacity(0.025))
        )
        .keyboardHighlight(keyboard.highlightedPath == item.path)
        .contentShape(Rectangle())
        .onHover { hovering in
            hoveredLeftoverID = hovering ? item.id : (hoveredLeftoverID == item.id ? nil : hoveredLeftoverID)
            if hovering {
                QuickLookCoordinator.shared.activePreviewPath = item.path
            } else if QuickLookCoordinator.shared.activePreviewPath == item.path {
                QuickLookCoordinator.shared.activePreviewPath = nil
            }
        }
        .onTapGesture {
            keyboard.highlight(item.path)
            viewModel.toggleLeftover(id: item.id)
        }
        .fileContextMenu(path: item.path)
    }
}
