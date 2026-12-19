import AppKit
import CoreKit
import DesignKit
import LargeFileKit
import SwiftUI

enum LargeFileThreshold: UInt64, CaseIterable, Identifiable {
    case mb50 = 50_000_000
    case mb100 = 100_000_000
    case mb250 = 250_000_000
    case mb500 = 500_000_000
    case gb1 = 1_000_000_000

    var id: UInt64 { rawValue }

    var label: String {
        switch self {
        case .mb50: return "50 MB"
        case .mb100: return "100 MB"
        case .mb250: return "250 MB"
        case .mb500: return "500 MB"
        case .gb1: return "1 GB"
        }
    }
}

@MainActor
final class LargeFileCleanerViewModel: ObservableObject {
    @Published var threshold: LargeFileThreshold = .mb50
    /// A folder the user picked instead of the default user folders.
    @Published var customRootPath: String?
    @Published var selectedCategory: LargeFileCategory? = nil
    @Published var sortByDate = false
    @Published var isScanning = false
    @Published var currentScanPath = ""
    @Published var scannedFiles = 0
    @Published var foundCount = 0
    @Published private(set) var wasCancelled = false
    /// False until the user starts the first scan; the page waits for them instead of scanning on open.
    @Published private(set) var hasStarted = false
    @Published var items: [LargeFileItem] = []
    @Published var isTrashing = false
    @Published var bannerMessage: String?
    @Published var bannerKind: StatusBannerKind = .success
    /// The last batch moved to the Trash, offered back on the banner.
    @Published var trashUndo: TrashUndoOffer?
    @Published private(set) var isRestoring = false
    /// The rows removed with `trashUndo`, put back in the list when the files are restored.
    private var lastTrashedRows: [LargeFileItem] = []

    private var scanTask: Task<Void, Never>?
    /// Threshold the current `items` were collected (or last narrowed) with.
    private var listedThreshold: LargeFileThreshold?

    var filteredItems: [LargeFileItem] {
        let base = selectedCategory.map { cat in items.filter { $0.category == cat } } ?? items
        if sortByDate {
            return base.sorted { $0.modifiedDate < $1.modifiedDate }
        }
        return base.sorted { $0.sizeBytes > $1.sizeBytes }
    }

    var selectedBytes: UInt64 {
        items.filter(\.isSelected).reduce(0) { $0 &+ $1.sizeBytes }
    }

    var selectedCount: Int {
        items.filter(\.isSelected).count
    }

    /// Selected files the current category filter hides. They are still moved to the Trash with
    /// the rest, so the page has to say they exist.
    var hiddenSelectedItems: [LargeFileItem] {
        guard let cat = selectedCategory else { return [] }
        return items.filter { $0.isSelected && $0.category != cat }
    }

    var totalBytes: UInt64 {
        items.reduce(0) { $0 &+ $1.sizeBytes }
    }

    var scanScopeLabel: String {
        if let custom = customRootPath {
            return (custom as NSString).lastPathComponent
        }
        return String(localized: "常用用户目录")
    }

    func pickCustomFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = String(localized: "选择扫描目录")
        if panel.runModal() == .OK, let url = panel.url {
            customRootPath = url.path
            startScan()
        }
    }

    func resetToDefaultFolders() {
        customRootPath = nil
        startScan()
    }

    func startScan() {
        scanTask?.cancel()
        hasStarted = true
        isScanning = true
        currentScanPath = String(localized: "正在扫描用户文件夹...")
        scannedFiles = 0
        foundCount = 0
        wasCancelled = false
        items = []
        listedThreshold = nil
        bannerMessage = nil
        trashUndo = nil

        let scanThreshold = threshold
        let scanner = LargeFileScanner(minSizeBytes: scanThreshold.rawValue)
        let directories = customRootPath.map { [$0] }
        scanTask = Task {
            for await progress in scanner.scan(directories: directories) {
                if Task.isCancelled { break }
                self.currentScanPath = progress.currentPath
                self.scannedFiles = progress.scannedFiles
                self.foundCount = progress.matchedCount
                if progress.isFinished {
                    self.items = progress.items
                    self.listedThreshold = scanThreshold
                    self.isScanning = false
                }
            }
        }
    }

    func cancelScan() {
        guard isScanning else { return }
        scanTask?.cancel()
        isScanning = false
        wasCancelled = true
    }

    /// Raising the threshold narrows the current list and keeps the selection; lowering it
    /// needs files the last scan skipped, so it scans again.
    func thresholdChanged() {
        // Before the first scan the picker only sets the threshold that scan will use.
        guard hasStarted else { return }
        if !isScanning, let listed = listedThreshold, threshold.rawValue >= listed.rawValue {
            items.removeAll { $0.sizeBytes < threshold.rawValue }
            listedThreshold = threshold
        } else {
            startScan()
        }
    }

    func toggleSelection(id: String) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        items[idx].isSelected.toggle()
    }

    func deselectAll() {
        for idx in items.indices {
            items[idx].isSelected = false
        }
    }

    func trashSelectedFiles() {
        let selected = items.filter(\.isSelected)
        guard !selected.isEmpty, !isTrashing else { return }
        isTrashing = true
        Task.detached(priority: .userInitiated) {
            let summary = LargeFileScanner.trashFiles(selected)
            await MainActor.run { [weak self] in
                guard let self else { return }
                let failedSet = Set(summary.failedPaths)
                let removedIDs = Set(selected.map(\.id).filter { !failedSet.contains($0) })
                self.items.removeAll { removedIDs.contains($0.id) }
                self.isTrashing = false
                let message: String
                if summary.failedPaths.isEmpty {
                    self.bannerKind = .success
                    message = String(localized: "已将 \(summary.removedCount) 个大文件移至废纸篓，共释放 \(ByteFormatter.formatBytes(summary.freedBytes))")
                } else {
                    self.bannerKind = .warning
                    message = String(localized: "已移至废纸篓 \(summary.removedCount) 个文件，另有 \(summary.failedPaths.count) 个文件因权限受限未能移除")
                }
                self.lastTrashedRows = selected.filter { removedIDs.contains($0.id) }
                self.trashUndo = TrashUndoOffer.make(items: summary.trashedItems, message: message)
                self.bannerMessage = message
            }
        }
    }

    /// Puts the last batch back where it was and lists those files again, unselected.
    func undoLastTrash() {
        guard let offer = trashUndo, !isRestoring else { return }
        isRestoring = true
        let trashed = offer.items
        Task.detached(priority: .userInitiated) {
            let result = TrashRestorer.restore(trashed)
            await MainActor.run { [weak self] in
                guard let self else { return }
                let restored = Set(result.restoredPaths)
                let listed = Set(self.items.map(\.path))
                let rows = self.lastTrashedRows
                    .filter { restored.contains($0.path) && !listed.contains($0.path) }
                    .map { row -> LargeFileItem in
                        var copy = row
                        copy.isSelected = false
                        return copy
                    }
                self.items.append(contentsOf: rows)
                self.lastTrashedRows = []
                self.trashUndo = nil
                self.isRestoring = false
                let banner = TrashUndoOffer.restoreBanner(result, note: String(localized: "已重新列出"))
                self.bannerKind = banner.kind
                self.bannerMessage = banner.message
            }
        }
    }
}

struct LargeFileCleanerView: View {
    @ObservedObject var viewModel: LargeFileCleanerViewModel
    @State private var showTrashConfirm = false
    @State private var hoveredItemID: String?
    @ObservedObject private var keyboard = ListKeyboardNavigator.shared

    private static let dateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateStyle = .medium
        df.timeStyle = .none
        return df
    }()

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

            if viewModel.isScanning {
                scanningView
            } else if viewModel.wasCancelled {
                ScanCancelledView(onRescan: { viewModel.startScan() })
            } else if !viewModel.hasStarted {
                ScanStartView(
                    icon: "folder.badge.gearshape",
                    title: String(localized: "查找 ≥ \(viewModel.threshold.label) 的大文件"),
                    detail: String(localized: "找出占用空间较多的文件，按类型分组列出。不会自动勾选任何文件，选中的文件会移到废纸篓，可以恢复。"),
                    folders: [String(localized: "下载"), String(localized: "桌面"), String(localized: "文稿"), String(localized: "影片"), String(localized: "音乐"), String(localized: "图片")],
                    onStart: { viewModel.startScan() },
                    onChooseFolder: { viewModel.pickCustomFolder() }
                )
            } else {
                filterBar
                hiddenSelectionNotice
                Divider().opacity(0.45)
                fileList
                Divider().opacity(0.55)
                bottomBar
            }
        }
        .confirmationDialog(
            "确认将 \(viewModel.selectedCount) 个大文件移至废纸篓？",
            isPresented: $showTrashConfirm,
            titleVisibility: .visible
        ) {
            Button("移至废纸篓（可恢复）", role: .destructive) {
                viewModel.trashSelectedFiles()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text(trashConfirmMessage)
        }
    }

    private var trashConfirmMessage: String {
        var text = String(localized: "预计释放 \(ByteFormatter.formatBytes(viewModel.selectedBytes))。文件会移到废纸篓，可以从废纸篓恢复。")
        let hidden = viewModel.hiddenSelectedItems.count
        if hidden > 0 {
            text += String(localized: "\n\n其中 \(hidden) 个文件不在当前显示的分类里。")
        }
        return text
    }

    private var topHeader: some View {
        ModuleHeaderView(
            title: String(localized: "大文件清理"),
            subtitle: String(localized: "找出下载、桌面、文稿和媒体文件夹里占空间多的文件")
        ) {
            Picker("阈值", selection: $viewModel.threshold) {
                ForEach(LargeFileThreshold.allCases) { t in
                    Text("≥ \(t.label)").tag(t)
                }
            }
            .labelsHidden()
            .frame(width: 96)
            .onChange(of: viewModel.threshold) { _ in
                viewModel.thresholdChanged()
            }

            Button {
                viewModel.pickCustomFolder()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "folder").font(.app(.caption))
                    Text(viewModel.scanScopeLabel).font(.app(.caption, weight: .medium))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
            }
            .buttonStyle(AppleSecondaryButtonStyle())
            .disabled(viewModel.isScanning)
            .help("选择要扫描的文件夹")

            if viewModel.customRootPath != nil {
                Button("默认目录") {
                    viewModel.resetToDefaultFolders()
                }
                .font(.app(.caption, weight: .medium))
                .buttonStyle(AppleSecondaryButtonStyle(horizontalPadding: 10, verticalPadding: 5))
                .disabled(viewModel.isScanning)
            }

            Button {
                viewModel.startScan()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.app(.body, weight: .medium))
                    .padding(6)
            }
            .buttonStyle(AppleSecondaryButtonStyle())
            .help("重新扫描")
            .accessibilityLabel("重新扫描")
        }
    }

    private var scanningView: some View {
        VStack(spacing: 14) {
            Spacer()
            LivelyScanRadarOrb(isScanning: true, isClean: false)
            Text("正在检索 ≥ \(viewModel.threshold.label) 的大文件...")
                .font(.app(.headline, weight: .semibold))
            Text("已检查 \(viewModel.scannedFiles) 个文件 · 已找到 \(viewModel.foundCount) 个大文件")
                .font(.app(.body, design: .rounded))
                .monospacedDigit()
                .foregroundColor(.accentColor)
            Text(viewModel.currentScanPath)
                .font(.app(.caption))
                .foregroundColor(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: 520)

            Button("取消扫描") {
                viewModel.cancelScan()
            }
            .font(.app(.body, weight: .medium))
            .buttonStyle(AppleSecondaryButtonStyle(horizontalPadding: 16, verticalPadding: 7))
            .padding(.top, 4)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var filterBar: some View {
        HStack(spacing: 6) {
            categoryChip(nil, title: String(localized: "全部 (\(viewModel.items.count))"))
            ForEach(LargeFileCategory.allCases, id: \.self) { cat in
                let count = viewModel.items.filter { $0.category == cat }.count
                if count > 0 || viewModel.selectedCategory == cat {
                    categoryChip(cat, title: "\(cat.displayName) (\(count))")
                }
            }

            Spacer()

            Button {
                viewModel.sortByDate.toggle()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.up.arrow.down").font(.app(.caption2))
                    Text(viewModel.sortByDate ? "按最早修改" : "按体积排序")
                        .font(.app(.caption, weight: .medium))
                }
                .foregroundColor(.secondary)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(Capsule().fill(Color.primary.opacity(0.05)))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
    }

    /// Tells the user that files they selected under another category will be trashed too.
    @ViewBuilder
    private var hiddenSelectionNotice: some View {
        let hidden = viewModel.hiddenSelectedItems
        let hiddenBytes: UInt64 = hidden.reduce(0) { $0 &+ $1.sizeBytes }
        if !hidden.isEmpty {
            HStack(spacing: 8) {
                Image(systemName: "eye.slash")
                    .font(.app(.caption))
                    .foregroundColor(.orange)
                Text("另有 \(hidden.count) 个已选文件（\(ByteFormatter.formatBytes(hiddenBytes))）不在当前分类里，也会一起移到废纸篓。")
                    .font(.app(.caption))
                    .foregroundColor(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Button("显示全部") {
                    viewModel.selectedCategory = nil
                }
                .font(.app(.caption, weight: .medium))
                .buttonStyle(AppleSecondaryButtonStyle(horizontalPadding: 10, verticalPadding: 4))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 7)
            .background(Color.orange.opacity(0.08))
        }
    }

    private func categoryChip(_ cat: LargeFileCategory?, title: String) -> some View {
        let isSelected = viewModel.selectedCategory == cat
        return Button {
            viewModel.selectedCategory = cat
        } label: {
            Text(title)
                .font(.app(.caption, weight: isSelected ? .semibold : .medium))
                .foregroundColor(isSelected ? .accentColor : .secondary)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(
                    Capsule().fill(isSelected ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.05))
                )
        }
        .buttonStyle(.plain)
    }

    private var fileList: some View {
        Group {
            if viewModel.filteredItems.isEmpty {
                VStack(spacing: 10) {
                    Spacer()
                    Image(systemName: "checkmark.seal.fill")
                        .font(.system(size: 32))
                        .foregroundColor(.green.opacity(0.85))
                    Text("未发现大于 \(viewModel.threshold.label) 的闲置文件")
                        .font(.app(.callout, weight: .medium))
                        .foregroundColor(.secondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 4) {
                            ForEach(viewModel.filteredItems) { item in
                                fileRow(item)
                                    .id(item.path)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                    }
                    .scrollsToKeyboardHighlight(proxy, highlightedPath: keyboard.highlightedPath)
                }
                .keyboardNavigableList(
                    id: "large_file",
                    rowPaths: viewModel.filteredItems.map(\.path),
                    onReturn: { path in viewModel.toggleSelection(id: path) }
                )
            }
        }
    }

    private func fileRow(_ item: LargeFileItem) -> some View {
        let isHovered = hoveredItemID == item.id
        return HStack(spacing: 10) {
            RemovalCheckbox(name: item.name, isSelected: item.isSelected) {
                viewModel.toggleSelection(id: item.id)
            }

            Image(systemName: item.category.iconName)
                .font(.app(.callout))
                .foregroundColor(.accentColor)
                .frame(width: 22)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.name)
                        .font(.app(.body, weight: .medium))
                        .lineLimit(1)
                    ApplePillBadge(text: item.category.displayName, tint: .secondary)
                }
                Text(item.path)
                    .font(.app(.caption2))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 8)

            Text(Self.dateFormatter.string(from: item.modifiedDate))
                .font(.app(.caption))
                .foregroundColor(.secondary)
                .frame(width: 86, alignment: .trailing)

            Text(ByteFormatter.formatBytes(item.sizeBytes))
                .font(.app(.body, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .frame(width: 78, alignment: .trailing)

            Button {
                QuickLookCoordinator.shared.preview(path: item.path)
            } label: {
                Image(systemName: "eye")
                    .font(.app(.caption))
                    .foregroundColor(.secondary)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("快速预览 (空格)")
            .accessibilityLabel("快速预览")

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
                .fill(
                    item.isSelected
                        ? Color.accentColor.opacity(0.09)
                        : (isHovered ? Color.primary.opacity(0.055) : Color.primary.opacity(0.025))
                )
        )
        .keyboardHighlight(keyboard.highlightedPath == item.path)
        .contentShape(Rectangle())
        .onHover { hovering in
            hoveredItemID = hovering ? item.id : (hoveredItemID == item.id ? nil : hoveredItemID)
            if hovering {
                QuickLookCoordinator.shared.activePreviewPath = item.path
            } else if QuickLookCoordinator.shared.activePreviewPath == item.path {
                QuickLookCoordinator.shared.activePreviewPath = nil
            }
        }
        .onTapGesture {
            keyboard.highlight(item.path)
            viewModel.toggleSelection(id: item.id)
        }
        .fileContextMenu(path: item.path)
    }

    private var bottomBar: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("共发现 \(viewModel.items.count) 个大文件 · 总计 \(ByteFormatter.formatBytes(viewModel.totalBytes))")
                    .font(.app(.body, weight: .medium))
                    .foregroundColor(.primary)
                Text("默认不自动勾选 · ↑↓ 选择，空格预览，回车勾选，右键更多操作")
                    .font(.app(.caption2))
                    .foregroundColor(.secondary)
            }

            Spacer()

            if viewModel.selectedCount > 0 {
                Button("取消选择") {
                    viewModel.deselectAll()
                }
                .font(.app(.body, weight: .medium))
                .buttonStyle(AppleSecondaryButtonStyle(horizontalPadding: 12, verticalPadding: 6))
                .disabled(viewModel.isTrashing)
            }

            Button {
                showTrashConfirm = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "trash")
                        .font(.app(.body, weight: .semibold))
                    Text(
                        viewModel.isTrashing
                            ? String(localized: "正在移至废纸篓...")
                            : (viewModel.selectedCount > 0
                                ? String(localized: "移至废纸篓 (\(ByteFormatter.formatBytes(viewModel.selectedBytes)))")
                                : String(localized: "请选择要清理的文件"))
                    )
                    .font(.app(.body, weight: .semibold))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
            .buttonStyle(ApplePrimaryButtonStyle(isDisabled: viewModel.selectedCount == 0 || viewModel.isTrashing))
            .disabled(viewModel.selectedCount == 0 || viewModel.isTrashing)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }
}
