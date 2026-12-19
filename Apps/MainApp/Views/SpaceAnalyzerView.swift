import AppKit
import CoreKit
import DesignKit
import SpaceAnalyzerKit
import SwiftUI

@MainActor
final class SpaceAnalyzerViewModel: ObservableObject {
    @Published var rootPath: String = FileManager.default.homeDirectoryForCurrentUser.path
    @Published var isScanning = false
    @Published var currentScanPath: String = ""
    @Published var scannedFiles: Int = 0
    @Published var scannedBytes: UInt64 = 0
    @Published var rootNode: SpaceNode?
    @Published private(set) var wasCancelled = false
    /// False until the user starts the first scan; the page waits for them instead of scanning on open.
    @Published private(set) var hasStarted = false
    @Published var navigationStack: [SpaceNode] = []
    @Published var isTrashing = false
    @Published var bannerMessage: String?
    @Published var bannerKind: StatusBannerKind = .success
    /// The last item moved to the Trash, offered back on the banner.
    @Published var trashUndo: TrashUndoOffer?
    @Published private(set) var isRestoring = false

    private let scanner = SpaceTreeScanner(maxDepth: 5, maxChildrenPerNode: 50)
    private var scanTask: Task<Void, Never>?

    var currentNode: SpaceNode? {
        navigationStack.last ?? rootNode
    }

    func startScan(path: String? = nil) {
        if let path {
            rootPath = path
        }
        scanTask?.cancel()
        hasStarted = true
        isScanning = true
        currentScanPath = rootPath
        scannedFiles = 0
        scannedBytes = 0
        rootNode = nil
        navigationStack = []
        wasCancelled = false
        bannerMessage = nil
        trashUndo = nil

        let target = rootPath
        scanTask = Task {
            for await progress in scanner.scan(rootPath: target) {
                if Task.isCancelled { break }
                self.currentScanPath = progress.currentPath
                self.scannedFiles = progress.scannedFiles
                self.scannedBytes = progress.scannedBytes
                if progress.isFinished, let node = progress.rootNode {
                    self.rootNode = node
                    self.navigationStack = [node]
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

    func drillInto(_ node: SpaceNode) {
        guard node.isDirectory else { return }
        if node.children.isEmpty {
            // Re-scan deeper when clicking a leaf directory beyond initial maxDepth
            startScan(path: node.path)
        } else {
            navigationStack.append(node)
        }
    }

    func navigateToBreadcrumb(index: Int) {
        guard index >= 0, index < navigationStack.count else { return }
        navigationStack = Array(navigationStack.prefix(index + 1))
    }

    func navigateUp() {
        guard navigationStack.count > 1 else { return }
        navigationStack.removeLast()
    }

    func chooseCustomFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = String(localized: "分析此目录")
        if panel.runModal() == .OK, let url = panel.url {
            startScan(path: url.path)
        }
    }

    func trashNode(_ node: SpaceNode) {
        guard !isTrashing else { return }
        isTrashing = true
        let targetPath = node.path
        let targetName = node.name
        let targetSize = node.sizeBytes
        Task.detached(priority: .userInitiated) {
            do {
                let trashed = try SpaceTreeScanner.trashNode(at: targetPath)
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.isTrashing = false
                    self.pruneNodeInMemory(atPath: targetPath)
                    self.bannerKind = .success
                    let message = String(localized: "已将「\(targetName)」移至废纸篓（\(ByteFormatter.formatBytes(targetSize))），空间分布已实时更新")
                    self.trashUndo = TrashUndoOffer.make(items: trashed.map { [$0] } ?? [], message: message)
                    self.bannerMessage = message
                }
            } catch {
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.isTrashing = false
                    self.bannerKind = .error
                    self.bannerMessage = String(localized: "操作失败：\(error.localizedDescription)")
                }
            }
        }
    }

    /// Puts the last trashed item back. The tree is not rebuilt here: a new scan counts it again.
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
                let banner = TrashUndoOffer.restoreBanner(result, note: String(localized: "重新扫描后会再计入空间分布"))
                self.bannerKind = banner.kind
                self.bannerMessage = banner.message
            }
        }
    }

    private func pruneNodeInMemory(atPath targetPath: String) {
        guard let root = rootNode else { return }
        guard let removal = root.removingNode(atPath: targetPath) else {
            // Root itself was trashed
            rootNode = nil
            navigationStack = []
            return
        }
        guard removal.didRemove else { return }

        let updatedRoot = removal.node
        rootNode = updatedRoot
        scannedBytes = updatedRoot.sizeBytes
        scannedFiles = updatedRoot.fileCount

        // Rebuild breadcrumb stack against the freshly pruned immutable tree
        let oldPaths = navigationStack.map(\.path)
        var rebuiltStack: [SpaceNode] = []
        for path in oldPaths {
            if let refreshed = updatedRoot.findNode(atPath: path) {
                rebuiltStack.append(refreshed)
            } else {
                break
            }
        }
        navigationStack = rebuiltStack.isEmpty ? [updatedRoot] : rebuiltStack
    }
}

struct SpaceAnalyzerView: View {
    @ObservedObject var viewModel: SpaceAnalyzerViewModel
    @State private var pendingTrashNode: SpaceNode?
    @State private var hoveredNodeID: String?
    @ObservedObject private var keyboard = ListKeyboardNavigator.shared

    private static let segmentColors: [Color] = [
        .blue, .indigo, .purple, .orange, .teal, .pink, .green, .gray
    ]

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
            } else if let current = viewModel.currentNode {
                analyzerContent(current)
            } else if viewModel.wasCancelled {
                ScanCancelledView(onRescan: { viewModel.startScan() })
            } else if !viewModel.hasStarted {
                ScanStartView(
                    icon: "internaldrive",
                    title: String(localized: "看看空间都用在了哪里"),
                    detail: String(localized: "统计文件夹的占用大小，可以逐层打开查看。也可以用上方的按钮换成下载、资源库或其他文件夹。"),
                    folders: [rootFolderLabel],
                    startTitle: String(localized: "开始分析"),
                    onStart: { viewModel.startScan() },
                    onChooseFolder: { viewModel.chooseCustomFolder() }
                )
            } else {
                Spacer()
                ProgressView()
                Spacer()
            }
        }
        .confirmationDialog(
            "确认将「\(pendingTrashNode?.name ?? "")」移至废纸篓？",
            isPresented: Binding(
                get: { pendingTrashNode != nil },
                set: { if !$0 { pendingTrashNode = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("移至废纸篓", role: .destructive) {
                if let node = pendingTrashNode {
                    viewModel.trashNode(node)
                }
                pendingTrashNode = nil
            }
            Button("取消", role: .cancel) { pendingTrashNode = nil }
        } message: {
            if let node = pendingTrashNode {
                Text("路径：\(node.path)\n占用空间：\(ByteFormatter.formatBytes(node.sizeBytes))")
            }
        }
    }

    private var rootFolderLabel: String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if viewModel.rootPath == home {
            return String(localized: "个人文件夹（含桌面、文稿、下载等）")
        }
        return (viewModel.rootPath as NSString).lastPathComponent
    }

    private var topHeader: some View {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return ModuleHeaderView(
            title: String(localized: "磁盘空间分析"),
            subtitle: String(localized: "看看每个文件夹占了多少空间，逐层找到占用大的地方")
        ) {
            quickDirChip(String(localized: "主目录"), path: home)
            quickDirChip(String(localized: "下载"), path: home + "/Downloads")
            quickDirChip(String(localized: "资源库"), path: home + "/Library")

            Button {
                viewModel.chooseCustomFolder()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "folder.badge.plus").font(.app(.caption))
                    Text("选择目录").font(.app(.caption, weight: .medium))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
            }
            .buttonStyle(AppleSecondaryButtonStyle())
        }
    }

    private func quickDirChip(_ title: String, path: String) -> some View {
        let isActive = viewModel.rootPath == path
        return Button {
            viewModel.startScan(path: path)
        } label: {
            Text(title)
                .font(.app(.caption, weight: isActive ? .semibold : .medium))
                .foregroundColor(isActive ? .accentColor : .secondary)
                .padding(.horizontal, 9)
                .padding(.vertical, 4.5)
                .background(
                    Capsule().fill(isActive ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.05))
                )
        }
        .buttonStyle(.plain)
    }

    private var scanningView: some View {
        VStack(spacing: 14) {
            Spacer()
            LivelyScanRadarOrb(isScanning: true, isClean: false)
            Text("正在扫描目录空间...")
                .font(.app(.headline, weight: .semibold))
            Text("已统计 \(viewModel.scannedFiles) 个文件 · \(ByteFormatter.formatBytes(viewModel.scannedBytes))")
                .font(.app(.callout, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundColor(.accentColor)
            Text(viewModel.currentScanPath)
                .font(.app(.caption))
                .foregroundColor(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: 520)

            Button("停止扫描") {
                viewModel.cancelScan()
            }
            .font(.app(.body, weight: .medium))
            .buttonStyle(AppleSecondaryButtonStyle(horizontalPadding: 16, verticalPadding: 7))
            .padding(.top, 4)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func analyzerContent(_ current: SpaceNode) -> some View {
        VStack(spacing: 0) {
            // Breadcrumb & Summary
            HStack(spacing: 8) {
                Button {
                    viewModel.navigateUp()
                } label: {
                    Image(systemName: "arrow.up")
                        .font(.app(.caption, weight: .semibold))
                        .padding(5)
                }
                .buttonStyle(AppleSecondaryButtonStyle())
                .disabled(viewModel.navigationStack.count <= 1)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(Array(viewModel.navigationStack.enumerated()), id: \.offset) { idx, node in
                            if idx > 0 {
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 9, weight: .semibold))
                                    .foregroundColor(.secondary.opacity(0.6))
                            }
                            Button {
                                viewModel.navigateToBreadcrumb(index: idx)
                            } label: {
                                Text(node.name)
                                    .font(.app(.body, weight: idx == viewModel.navigationStack.count - 1 ? .semibold : .regular))
                                    .foregroundColor(idx == viewModel.navigationStack.count - 1 ? .primary : .secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                Spacer()

                Text("总计 \(ByteFormatter.formatBytes(current.sizeBytes)) · \(current.fileCount) 个文件")
                    .font(.app(.body, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundColor(.secondary)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 10)

            // Segmented Proportional Capacity Bar
            segmentedBar(for: current)
                .padding(.horizontal, 18)
                .padding(.bottom, 12)

            Divider().opacity(0.5)

            // Children Table
            if current.children.isEmpty {
                VStack(spacing: 8) {
                    Spacer()
                    Image(systemName: "folder")
                        .font(.system(size: 32))
                        .foregroundColor(.secondary.opacity(0.5))
                    Text("当前目录为空或没有可访问的子项")
                        .font(.app(.callout))
                        .foregroundColor(.secondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 4) {
                            let parentTotal = max(UInt64(1), current.sizeBytes)
                            ForEach(Array(current.children.enumerated()), id: \.element.id) { idx, child in
                                childRow(child, colorIndex: idx, parentTotal: parentTotal)
                                    .id(child.path)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                    }
                    .scrollsToKeyboardHighlight(proxy, highlightedPath: keyboard.highlightedPath)
                }
                .keyboardNavigableList(
                    id: "space_analyze",
                    rowPaths: current.children.map(\.path),
                    onReturn: { path in drillIntoChild(atPath: path, of: current) },
                    onRight: { path in drillIntoChild(atPath: path, of: current) },
                    onLeft: { viewModel.navigateUp() }
                )
            }
        }
    }

    private func segmentedBar(for current: SpaceNode) -> some View {
        let total = max(UInt64(1), current.sizeBytes)
        let topSlices = Array(current.children.prefix(7))
        let topSum = topSlices.reduce(UInt64(0)) { $0 &+ $1.sizeBytes }
        let remainder = current.sizeBytes > topSum ? current.sizeBytes - topSum : 0
        let hoveredChild = hoveredNodeID.flatMap { id in current.children.first(where: { $0.id == id }) }

        return VStack(alignment: .leading, spacing: 7) {
            GeometryReader { geo in
                HStack(spacing: 1.5) {
                    ForEach(Array(topSlices.enumerated()), id: \.element.id) { idx, child in
                        let frac = Double(child.sizeBytes) / Double(total)
                        let isSliceHovered = hoveredNodeID == child.id
                        let isDimmed = hoveredNodeID != nil && !isSliceHovered
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(Self.segmentColors[idx % Self.segmentColors.count].opacity(isDimmed ? 0.35 : 1.0))
                            .frame(width: max(4, geo.size.width * frac))
                            .scaleEffect(y: isSliceHovered ? 1.18 : 1.0)
                            .animation(.easeOut(duration: 0.14), value: hoveredNodeID)
                            .contentShape(Rectangle())
                            .onHover { hovering in
                                hoveredNodeID = hovering ? child.id : (hoveredNodeID == child.id ? nil : hoveredNodeID)
                            }
                            .onTapGesture {
                                if child.isDirectory {
                                    viewModel.drillInto(child)
                                }
                            }
                            .help("\(child.name) · \(ByteFormatter.formatBytes(child.sizeBytes))")
                    }
                    if remainder > 0 {
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(Color.secondary.opacity(hoveredNodeID != nil ? 0.14 : 0.28))
                            .frame(maxWidth: .infinity)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            }
            .frame(height: 14)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(Color.primary.opacity(0.06))
            )

            // Compact Legend + Live Hover Callout
            HStack(spacing: 12) {
                if let active = hoveredChild {
                    let pct = Double(active.sizeBytes) / Double(total) * 100.0
                    HStack(spacing: 6) {
                        Image(systemName: active.isDirectory ? "folder.fill" : "doc.fill")
                            .font(.app(.caption2))
                            .foregroundColor(.accentColor)
                        Text(active.name)
                            .font(.app(.caption, weight: .semibold))
                            .foregroundColor(.primary)
                            .lineLimit(1)
                        Text("\(ByteFormatter.formatBytes(active.sizeBytes)) (\(String(format: "%.1f%%", pct)))")
                            .font(.app(.caption2, weight: .medium, design: .rounded))
                            .monospacedDigit()
                            .foregroundColor(.accentColor)
                    }
                } else {
                    ForEach(Array(topSlices.prefix(5).enumerated()), id: \.element.id) { idx, child in
                        HStack(spacing: 4) {
                            Circle()
                                .fill(Self.segmentColors[idx % Self.segmentColors.count])
                                .frame(width: 7, height: 7)
                            Text(child.name)
                                .font(.app(.caption2))
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                        }
                        .onHover { hovering in
                            hoveredNodeID = hovering ? child.id : (hoveredNodeID == child.id ? nil : hoveredNodeID)
                        }
                    }
                }
                Spacer()
                Text("↑↓ 选择 · 空格预览 · ← 上一级")
                    .font(.app(.caption2))
                    .foregroundColor(.secondary.opacity(0.75))
            }
        }
    }

    /// Opens a folder chosen with the keyboard; files have nothing to open.
    private func drillIntoChild(atPath path: String, of current: SpaceNode) {
        guard let child = current.children.first(where: { $0.path == path }), child.isDirectory else { return }
        viewModel.drillInto(child)
    }

    private func childRow(_ node: SpaceNode, colorIndex: Int, parentTotal: UInt64) -> some View {
        let ratio = min(1.0, Double(node.sizeBytes) / Double(parentTotal))
        let pct = ratio * 100.0
        let barColor = Self.segmentColors[colorIndex % Self.segmentColors.count]
        let isHovered = hoveredNodeID == node.id

        return HStack(spacing: 10) {
            Image(systemName: node.isDirectory ? "folder.fill" : "doc.fill")
                .font(.app(.callout))
                .foregroundColor(node.isDirectory ? barColor : .secondary)
                .frame(width: 20)

            VStack(alignment: .leading, spacing: 2) {
                Text(node.name)
                    .font(.app(.body, weight: .medium))
                    .foregroundColor(.primary)
                    .lineLimit(1)
                if node.isDirectory {
                    Text("\(node.fileCount) 个文件")
                        .font(.app(.caption2))
                        .foregroundColor(.secondary)
                }
            }
            .frame(width: 220, alignment: .leading)

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.06))
                    Capsule().fill(barColor.opacity(0.82))
                        .frame(width: max(4, geo.size.width * ratio))
                }
            }
            .frame(height: 6)

            Text(String(format: "%.1f%%", pct))
                .font(.app(.caption, design: .rounded))
                .monospacedDigit()
                .foregroundColor(.secondary)
                .frame(width: 44, alignment: .trailing)

            Text(ByteFormatter.formatBytes(node.sizeBytes))
                .font(.app(.body, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .frame(width: 74, alignment: .trailing)

            HStack(spacing: 6) {
                Button {
                    QuickLookCoordinator.shared.preview(path: node.path)
                } label: {
                    Image(systemName: "eye")
                        .font(.app(.caption))
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
                .help("快速预览 (空格)")
                .accessibilityLabel("快速预览")

                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: node.path)])
                } label: {
                    Image(systemName: "magnifyingglass")
                        .font(.app(.caption))
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
                .help("在访达中显示")
                .accessibilityLabel("在访达中显示")

                if PathSafetyGuard.isSafeTrashTarget(node.path) {
                    Button {
                        pendingTrashNode = node
                    } label: {
                        Image(systemName: "trash")
                            .font(.app(.caption))
                            .foregroundColor(.red.opacity(0.8))
                    }
                    .buttonStyle(.plain)
                    .disabled(viewModel.isTrashing)
                    .help("移至废纸篓")
                    .accessibilityLabel("移至废纸篓")
                }

                if node.isDirectory {
                    Image(systemName: "chevron.right")
                        .font(.app(.caption2, weight: .semibold))
                        .foregroundColor(.secondary.opacity(0.55))
                } else {
                    Spacer().frame(width: 8)
                }
            }
            .frame(width: 74, alignment: .trailing)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isHovered ? barColor.opacity(0.11) : Color.primary.opacity(0.025))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(isHovered ? barColor.opacity(0.32) : Color.clear, lineWidth: 0.9)
        )
        .contentShape(Rectangle())
        .onHover { hovering in
            hoveredNodeID = hovering ? node.id : (hoveredNodeID == node.id ? nil : hoveredNodeID)
            if hovering {
                QuickLookCoordinator.shared.activePreviewPath = node.path
            } else if QuickLookCoordinator.shared.activePreviewPath == node.path {
                QuickLookCoordinator.shared.activePreviewPath = nil
            }
        }
        .keyboardHighlight(keyboard.highlightedPath == node.path)
        .onTapGesture {
            keyboard.highlight(node.path)
            if node.isDirectory {
                viewModel.drillInto(node)
            }
        }
        .fileContextMenu(
            path: node.path,
            canTrash: PathSafetyGuard.isSafeTrashTarget(node.path)
        ) {
            pendingTrashNode = node
        }
    }
}
