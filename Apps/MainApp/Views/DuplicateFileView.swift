import AppKit
import CoreKit
import DesignKit
import DuplicateFileKit
import SwiftUI

enum DuplicateMinSize: UInt64, CaseIterable, Identifiable {
    case kb100 = 102_400
    case mb1 = 1_048_576
    case mb10 = 10_485_760
    case mb50 = 52_428_800

    var id: UInt64 { rawValue }

    var label: String {
        switch self {
        case .kb100: return "100 KB+"
        case .mb1: return "1 MB+"
        case .mb10: return "10 MB+"
        case .mb50: return "50 MB+"
        }
    }
}

@MainActor
final class DuplicateFileViewModel: ObservableObject {
    @Published var minSize: DuplicateMinSize = .kb100
    @Published var keepStrategy: DuplicateKeepStrategy = .keepNewest
    @Published var customRootPath: String?
    @Published var isScanning = false
    @Published var scanStage: DuplicateScanStage = .walking
    @Published var currentScanPath = ""
    @Published var scannedFiles = 0
    @Published private(set) var wasCancelled = false
    /// False until the user starts the first scan; the page waits for them instead of scanning on open.
    @Published private(set) var hasStarted = false
    @Published var groups: [DuplicateGroup] = []
    @Published var isTrashing = false
    @Published var bannerMessage: String?
    @Published var bannerKind: StatusBannerKind = .success
    /// The last batch moved to the Trash, offered back on the banner.
    @Published var trashUndo: TrashUndoOffer?
    @Published private(set) var isRestoring = false
    /// The groups as they were before the last batch went to the Trash, to rebuild them when
    /// the files are put back.
    private var groupsBeforeTrash: [DuplicateGroup] = []

    private var scanTask: Task<Void, Never>?
    /// Minimum size the current `groups` were collected (or last narrowed) with.
    private var listedMinSize: DuplicateMinSize?

    var selectedCount: Int {
        groups.reduce(0) { $0 + $1.selectedCount }
    }

    var selectedBytes: UInt64 {
        groups.reduce(0) { $0 &+ $1.selectedBytes }
    }

    var totalReclaimableBytes: UInt64 {
        groups.reduce(0) { $0 &+ $1.reclaimableBytes }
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
        scanStage = .walking
        currentScanPath = String(localized: "正在扫描重复文件...")
        scannedFiles = 0
        wasCancelled = false
        groups = []
        listedMinSize = nil
        bannerMessage = nil
        trashUndo = nil

        let scanMinSize = minSize
        let roots = customRootPath.map { [$0] }
        let scanner = DuplicateFileScanner(
            minSizeBytes: scanMinSize.rawValue,
            scanRoots: roots,
            keepStrategy: keepStrategy
        )

        scanTask = Task {
            for await progress in scanner.scan() {
                if Task.isCancelled { break }
                self.scanStage = progress.stage
                self.currentScanPath = progress.currentPath
                self.scannedFiles = progress.scannedFiles
                if progress.isFinished {
                    self.groups = progress.groups
                    self.listedMinSize = scanMinSize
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

    /// Raising the minimum size narrows the current groups and keeps the selection; lowering
    /// it needs files the last scan skipped, so it scans again.
    func minSizeChanged() {
        // Before the first scan the picker only sets the size that scan will use.
        guard hasStarted else { return }
        if !isScanning, let listed = listedMinSize, minSize.rawValue >= listed.rawValue {
            groups.removeAll { $0.fileSizeBytes < minSize.rawValue }
            listedMinSize = minSize
        } else {
            startScan()
        }
    }

    func applyStrategy(_ strategy: DuplicateKeepStrategy) {
        keepStrategy = strategy
        for idx in groups.indices {
            groups[idx].applyKeepStrategy(strategy)
        }
    }

    func toggleFileSelection(groupID: String, fileID: String) {
        guard let gIdx = groups.firstIndex(where: { $0.id == groupID }),
              let fIdx = groups[gIdx].files.firstIndex(where: { $0.id == fileID })
        else { return }
        if isLastKept(groupID: groupID, fileID: fileID) {
            bannerKind = .warning
            bannerMessage = String(localized: "每组重复文件至少要保留一份，请先取消勾选另一份副本再选择这一份。")
            return
        }
        groups[gIdx].files[fIdx].isSelected.toggle()
    }

    /// True when `fileID` is the only unselected copy left in its group, so selecting it would
    /// move every copy to the Trash.
    func isLastKept(groupID: String, fileID: String) -> Bool {
        guard let group = groups.first(where: { $0.id == groupID }),
              let file = group.files.first(where: { $0.id == fileID }),
              !file.isSelected
        else { return false }
        return group.files.filter { !$0.isSelected }.count <= 1
    }

    func deselectAll() {
        for gIdx in groups.indices {
            for fIdx in groups[gIdx].files.indices {
                groups[gIdx].files[fIdx].isSelected = false
            }
        }
    }

    func trashSelectedFiles() {
        // Never trash a whole group, even if a selection slipped past `toggleFileSelection`.
        let selected = groups
            .filter { $0.files.contains { !$0.isSelected } }
            .flatMap { $0.files.filter(\.isSelected) }
        guard !selected.isEmpty, !isTrashing else { return }
        isTrashing = true
        groupsBeforeTrash = groups
        Task.detached(priority: .userInitiated) {
            let summary = DuplicateFileScanner.trashFiles(selected)
            await MainActor.run { [weak self] in
                guard let self else { return }
                let failedSet = Set(summary.failedPaths)
                let removedIDs = Set(selected.map(\.id).filter { !failedSet.contains($0) })

                for idx in self.groups.indices {
                    self.groups[idx].files.removeAll { removedIDs.contains($0.id) }
                }
                self.groups.removeAll { $0.files.count <= 1 }
                self.isTrashing = false
                let message: String
                if summary.failedPaths.isEmpty {
                    self.bannerKind = .success
                    message = String(localized: "已将 \(summary.removedCount) 个重复副本移至废纸篓，共释放 \(ByteFormatter.formatBytes(summary.freedBytes))")
                } else {
                    self.bannerKind = .warning
                    message = String(localized: "已移至废纸篓 \(summary.removedCount) 个副本，另有 \(summary.failedPaths.count) 个文件因权限受限未能移除")
                }
                self.trashUndo = TrashUndoOffer.make(items: summary.trashedItems, message: message)
                self.bannerMessage = message
            }
        }
    }

    /// Puts the last batch back where it was and shows those files in their groups again,
    /// unselected. Selections made since then are kept.
    func undoLastTrash() {
        guard let offer = trashUndo, !isRestoring else { return }
        isRestoring = true
        let trashed = offer.items
        Task.detached(priority: .userInitiated) {
            let result = TrashRestorer.restore(trashed)
            await MainActor.run { [weak self] in
                guard let self else { return }
                let restored = Set(result.restoredPaths)
                let trashedPaths = Set(trashed.map(\.originalPath))
                var currentSelection: [String: Bool] = [:]
                for group in self.groups {
                    for item in group.files {
                        currentSelection[item.path] = item.isSelected
                    }
                }
                var rebuilt = self.groupsBeforeTrash
                for idx in rebuilt.indices {
                    rebuilt[idx].files = rebuilt[idx].files.compactMap { item -> DuplicateFileItem? in
                        var copy = item
                        if restored.contains(item.path) {
                            copy.isSelected = false
                            return copy
                        }
                        // Still in the Trash: leave it out.
                        if trashedPaths.contains(item.path) { return nil }
                        // A kept copy whose group left the list once it had no duplicates.
                        copy.isSelected = currentSelection[item.path] ?? false
                        return copy
                    }
                }
                self.groups = rebuilt.filter { $0.files.count > 1 }
                self.groupsBeforeTrash = []
                self.trashUndo = nil
                self.isRestoring = false
                let banner = TrashUndoOffer.restoreBanner(result, note: String(localized: "已重新列出"))
                self.bannerKind = banner.kind
                self.bannerMessage = banner.message
            }
        }
    }
}

struct DuplicateFileView: View {
    @ObservedObject var viewModel: DuplicateFileViewModel
    @State private var showTrashConfirm = false
    @State private var hoveredFileID: String?
    @ObservedObject private var keyboard = ListKeyboardNavigator.shared

    private static let dateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateStyle = .short
        df.timeStyle = .short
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
                    icon: "square.on.square",
                    title: String(localized: "查找内容完全相同的文件"),
                    detail: String(localized: "逐字节比对内容，只把完全相同的文件归为一组。每组至少保留一份，选中的副本会移到废纸篓，可以恢复。"),
                    folders: [String(localized: "下载"), String(localized: "桌面"), String(localized: "文稿"), String(localized: "影片"), String(localized: "图片"), String(localized: "音乐")],
                    onStart: { viewModel.startScan() },
                    onChooseFolder: { viewModel.pickCustomFolder() }
                )
            } else {
                toolbarRow
                Divider().opacity(0.45)
                groupList
                Divider().opacity(0.55)
                bottomBar
            }
        }
        .confirmationDialog(
            "确认将 \(viewModel.selectedCount) 个重复副本移至废纸篓？",
            isPresented: $showTrashConfirm,
            titleVisibility: .visible
        ) {
            Button("移至废纸篓（可恢复）", role: .destructive) {
                viewModel.trashSelectedFiles()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("预计释放 \(ByteFormatter.formatBytes(viewModel.selectedBytes))。每组至少保留一份，移除的副本可在废纸篓中恢复。")
        }
    }

    private var topHeader: some View {
        ModuleHeaderView(
            title: String(localized: "重复文件清理"),
            subtitle: String(localized: "找出内容完全相同的文件，每组至少保留一份")
        ) {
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
            .help("选择自定义扫描目录")

            if viewModel.customRootPath != nil {
                Button("默认目录") {
                    viewModel.resetToDefaultFolders()
                }
                .font(.app(.caption, weight: .medium))
                .buttonStyle(AppleSecondaryButtonStyle(horizontalPadding: 10, verticalPadding: 5))
            }

            Button {
                viewModel.startScan()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.app(.body, weight: .semibold))
                    .frame(width: 28, height: 26)
            }
            .buttonStyle(AppleSecondaryButtonStyle())
            .disabled(viewModel.isScanning)
            .help("重新扫描")
            .accessibilityLabel("重新扫描")
        }
    }

    private var scanningView: some View {
        VStack(spacing: 16) {
            Spacer()
            LivelyScanRadarOrb(isScanning: true, isClean: false)
            Text(viewModel.scanStage.title)
                .font(.app(.headline, weight: .semibold))
            Text("已遍历 \(viewModel.scannedFiles) 个文件")
                .font(.app(.body))
                .monospacedDigit()
                .foregroundColor(.secondary)
            Text(viewModel.currentScanPath)
                .font(.app(.caption))
                .foregroundColor(.secondary.opacity(0.8))
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: 520)

            Button("取消扫描") {
                viewModel.cancelScan()
            }
            .font(.app(.body, weight: .medium))
            .buttonStyle(AppleSecondaryButtonStyle(horizontalPadding: 16, verticalPadding: 7))
            .padding(.top, 6)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var toolbarRow: some View {
        HStack(spacing: 12) {
            HStack(spacing: 6) {
                Text("最小体积:")
                    .font(.app(.caption))
                    .foregroundColor(.secondary)
                Picker("", selection: $viewModel.minSize) {
                    ForEach(DuplicateMinSize.allCases) { size in
                        Text(size.label).tag(size)
                    }
                }
                .labelsHidden()
                .frame(width: 96)
                .onChange(of: viewModel.minSize) { _ in
                    viewModel.minSizeChanged()
                }
            }

            Divider().frame(height: 16)

            HStack(spacing: 6) {
                Text("智能保留:")
                    .font(.app(.caption))
                    .foregroundColor(.secondary)
                Picker("", selection: Binding(
                    get: { viewModel.keepStrategy },
                    set: { viewModel.applyStrategy($0) }
                )) {
                    ForEach(DuplicateKeepStrategy.allCases) { strategy in
                        Text(strategy.title).tag(strategy)
                    }
                }
                .labelsHidden()
                .frame(width: 126)
            }

            Spacer()

            Text("共 \(viewModel.groups.count) 组重复 · 可释放 \(ByteFormatter.formatBytes(viewModel.totalReclaimableBytes))")
                .font(.app(.caption, weight: .medium))
                .monospacedDigit()
                .foregroundColor(.secondary)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 8)
    }

    private var groupList: some View {
        Group {
            if viewModel.groups.isEmpty {
                VStack(spacing: 10) {
                    Spacer()
                    Image(systemName: "checkmark.seal.fill")
                        .font(.system(size: 36))
                        .foregroundStyle(ApplePalette.mintGradient)
                    Text("未发现重复文件")
                        .font(.app(.headline, weight: .semibold))
                    Text("当前扫描范围内没有内容完全相同的文件副本")
                        .font(.app(.body))
                        .foregroundColor(.secondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 10) {
                            ForEach(viewModel.groups) { group in
                                duplicateGroupCard(group)
                            }
                        }
                        .padding(16)
                    }
                    .scrollsToKeyboardHighlight(proxy, highlightedPath: keyboard.highlightedPath)
                }
                .keyboardNavigableList(
                    id: "duplicate_file",
                    rowPaths: viewModel.groups.flatMap { $0.files.map(\.path) },
                    onReturn: { path in
                        guard let group = viewModel.groups.first(where: { $0.files.contains { $0.path == path } }) else { return }
                        viewModel.toggleFileSelection(groupID: group.id, fileID: path)
                    }
                )
            }
        }
    }

    private func duplicateGroupCard(_ group: DuplicateGroup) -> some View {
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "doc.on.doc.fill")
                    .font(.app(.body))
                    .foregroundColor(.cyan)
                Text(group.displayName)
                    .font(.app(.callout, weight: .semibold))
                    .lineLimit(1)
                ApplePillBadge(text: String(localized: "\(group.files.count) 份"), tint: .cyan)
                Spacer()
                Text("单份 \(ByteFormatter.formatBytes(group.fileSizeBytes)) · 可省 \(ByteFormatter.formatBytes(group.reclaimableBytes))")
                    .font(.app(.caption, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundColor(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(Color.primary.opacity(0.03))

            Divider().opacity(0.45)

            VStack(spacing: 0) {
                ForEach(group.files) { file in
                    let isHovered = hoveredFileID == file.id
                    HStack(spacing: 10) {
                        RemovalCheckbox(name: file.fileName, isSelected: file.isSelected) {
                            viewModel.toggleFileSelection(groupID: group.id, fileID: file.id)
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(file.fileName)
                                    .font(.app(.body, weight: .medium))
                                    .lineLimit(1)
                                if !file.isSelected {
                                    ApplePillBadge(text: String(localized: "保留"), tint: .green)
                                } else {
                                    ApplePillBadge(text: String(localized: "移至废纸篓"), tint: .red)
                                }
                            }
                            Text(file.directoryPath)
                                .font(.app(.caption2))
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }

                        Spacer(minLength: 8)

                        Text(Self.dateFormatter.string(from: file.modifiedDate))
                            .font(.app(.caption2))
                            .monospacedDigit()
                            .foregroundColor(.secondary)

                        Button {
                            QuickLookCoordinator.shared.preview(path: file.path)
                        } label: {
                            Image(systemName: "eye")
                                .font(.app(.caption))
                                .foregroundColor(.secondary)
                                .frame(width: 24, height: 24)
                                .background(Circle().fill(Color.primary.opacity(0.05)))
                        }
                        .buttonStyle(.plain)
                        .help("快速预览 (空格)")
                        .accessibilityLabel("快速预览")

                        Button {
                            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: file.path)])
                        } label: {
                            Image(systemName: "magnifyingglass")
                                .font(.app(.caption))
                                .foregroundColor(.secondary)
                                .frame(width: 24, height: 24)
                                .background(Circle().fill(Color.primary.opacity(0.05)))
                        }
                        .buttonStyle(.plain)
                        .help("在访达中显示")
                        .accessibilityLabel("在访达中显示")
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(
                        file.isSelected
                            ? Color.accentColor.opacity(isHovered ? 0.12 : 0.08)
                            : (isHovered ? Color.primary.opacity(0.04) : Color.clear)
                    )
                    .keyboardHighlight(keyboard.highlightedPath == file.path, cornerRadius: 6)
                    .id(file.path)
                    .contentShape(Rectangle())
                    .onHover { hovering in
                        hoveredFileID = hovering ? file.id : (hoveredFileID == file.id ? nil : hoveredFileID)
                        if hovering {
                            QuickLookCoordinator.shared.activePreviewPath = file.path
                        } else if QuickLookCoordinator.shared.activePreviewPath == file.path {
                            QuickLookCoordinator.shared.activePreviewPath = nil
                        }
                    }
                    .onTapGesture {
                        keyboard.highlight(file.path)
                        viewModel.toggleFileSelection(groupID: group.id, fileID: file.id)
                    }
                    .fileContextMenu(path: file.path)

                    if file.id != group.files.last?.id {
                        Divider().opacity(0.3).padding(.leading, 36)
                    }
                }
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.75))
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.8)
                )
        )
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    private var bottomBar: some View {
        HStack(spacing: 10) {
            Button("取消选择") {
                viewModel.deselectAll()
            }
            .font(.app(.body, weight: .medium))
            .buttonStyle(AppleSecondaryButtonStyle(horizontalPadding: 12, verticalPadding: 6))
            .disabled(viewModel.selectedCount == 0 || viewModel.isTrashing)

            Button("智能推荐") {
                viewModel.applyStrategy(viewModel.keepStrategy)
            }
            .font(.app(.body, weight: .medium))
            .buttonStyle(AppleSecondaryButtonStyle(horizontalPadding: 12, verticalPadding: 6))
            .disabled(viewModel.groups.isEmpty || viewModel.isTrashing)

            Spacer()

            VStack(alignment: .trailing, spacing: 1) {
                Text("已选 \(viewModel.selectedCount) 个副本")
                    .font(.app(.caption))
                    .foregroundColor(.secondary)
                Text(ByteFormatter.formatBytes(viewModel.selectedBytes))
                    .font(.app(.callout, weight: .bold, design: .rounded))
                    .monospacedDigit()
            }

            Button {
                showTrashConfirm = true
            } label: {
                Text(viewModel.isTrashing ? "正在处理..." : "移至废纸篓")
                    .font(.app(.callout, weight: .semibold))
                    .padding(.horizontal, 18)
                    .padding(.vertical, 8)
            }
            .buttonStyle(ApplePrimaryButtonStyle(isDisabled: viewModel.selectedCount == 0 || viewModel.isTrashing))
            .disabled(viewModel.selectedCount == 0 || viewModel.isTrashing)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
    }
}
