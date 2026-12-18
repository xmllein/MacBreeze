import AppKit
import CoreKit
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
    @Published var groups: [DuplicateGroup] = []
    @Published var isTrashing = false
    @Published var bannerMessage: String?
    @Published var bannerKind: StatusBannerKind = .success

    private var scanTask: Task<Void, Never>?

    var selectedCount: Int {
        groups.reduce(0) { $0 + $1.selectedCount }
    }

    var selectedBytes: UInt64 {
        groups.reduce(0) { $0 &+ $1.selectedBytes }
    }

    var totalReclaimableBytes: UInt64 {
        groups.reduce(0) { $0 &+ $1.reclaimableBytes }
    }

    var fullySelectedGroupCount: Int {
        groups.filter { !$0.files.isEmpty && $0.files.allSatisfy(\.isSelected) }.count
    }

    var scanScopeLabel: String {
        if let custom = customRootPath {
            return (custom as NSString).lastPathComponent
        }
        return "常用用户目录"
    }

    func pickCustomFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "选择扫描目录"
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
        isScanning = true
        scanStage = .walking
        currentScanPath = "正在扫描重复文件..."
        scannedFiles = 0
        groups = []
        bannerMessage = nil

        let roots = customRootPath.map { [$0] }
        let scanner = DuplicateFileScanner(
            minSizeBytes: minSize.rawValue,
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
                    self.isScanning = false
                }
            }
            if Task.isCancelled {
                self.isScanning = false
            }
        }
    }

    func cancelScan() {
        scanTask?.cancel()
        isScanning = false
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
        groups[gIdx].files[fIdx].isSelected.toggle()
    }

    func deselectAll() {
        for gIdx in groups.indices {
            for fIdx in groups[gIdx].files.indices {
                groups[gIdx].files[fIdx].isSelected = false
            }
        }
    }

    func trashSelectedFiles() {
        let selected = groups.flatMap { $0.files.filter(\.isSelected) }
        guard !selected.isEmpty, !isTrashing else { return }
        isTrashing = true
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
                if summary.failedPaths.isEmpty {
                    self.bannerKind = .success
                    self.bannerMessage = "已将 \(summary.removedCount) 个重复副本移至废纸篓，共释放 \(ByteFormatter.formatBytes(summary.freedBytes))"
                } else {
                    self.bannerKind = .warning
                    self.bannerMessage = "已移至废纸篓 \(summary.removedCount) 个副本，另有 \(summary.failedPaths.count) 个文件因权限受限未能移除"
                }
            }
        }
    }
}

struct DuplicateFileView: View {
    @ObservedObject var viewModel: DuplicateFileViewModel
    let onBack: () -> Void
    @State private var showTrashConfirm = false
    @State private var hoveredFileID: String?

    private static let dateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateStyle = .short
        df.timeStyle = .short
        df.locale = Locale(identifier: "zh_CN")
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
                    autoDismissSeconds: viewModel.bannerKind == .warning ? 7.0 : 4.5,
                    onDismiss: { viewModel.bannerMessage = nil }
                )
            }

            if viewModel.isScanning {
                scanningView
            } else {
                toolbarRow
                Divider().opacity(0.45)
                groupList
                Divider().opacity(0.55)
                bottomBar
            }
        }
        .onAppear {
            if viewModel.groups.isEmpty && !viewModel.isScanning {
                viewModel.startScan()
            }
        }
        .onDisappear { viewModel.cancelScan() }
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
            if viewModel.fullySelectedGroupCount > 0 {
                Text("⚠️ 注意：有 \(viewModel.fullySelectedGroupCount) 组重复文件的所有副本均已勾选，确认后这些组将不保留任何本地副本！预计释放 \(ByteFormatter.formatBytes(viewModel.selectedBytes))（可在废纸篓中恢复）。")
            } else {
                Text("预计释放 \(ByteFormatter.formatBytes(viewModel.selectedBytes))。每组保留的文件不受影响，删除项可在废纸篓中恢复。")
            }
        }
    }

    private var topHeader: some View {
        ModuleHeaderView(
            title: "重复文件清理",
            subtitle: "体积筛选 → 首尾抽样 → SHA-256 全量校验，100% 精准去重",
            onBack: {
                viewModel.cancelScan()
                onBack()
            }
        ) {
            Button {
                viewModel.pickCustomFolder()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "folder").font(.system(size: 11))
                    Text(viewModel.scanScopeLabel).font(.system(size: 11.5, weight: .medium))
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
                .font(.system(size: 11.5, weight: .medium))
                .buttonStyle(AppleSecondaryButtonStyle(horizontalPadding: 10, verticalPadding: 5))
            }

            Button {
                viewModel.startScan()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 12, weight: .semibold))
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
            Text(viewModel.scanStage.rawValue)
                .font(.system(size: 15, weight: .semibold))
            Text("已遍历 \(viewModel.scannedFiles) 个文件")
                .font(.system(size: 12))
                .monospacedDigit()
                .foregroundColor(.secondary)
            Text(viewModel.currentScanPath)
                .font(.system(size: 11))
                .foregroundColor(.secondary.opacity(0.8))
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: 520)

            Button("取消扫描") {
                viewModel.cancelScan()
            }
            .font(.system(size: 12.5, weight: .medium))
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
                    .font(.system(size: 11.5))
                    .foregroundColor(.secondary)
                Picker("", selection: $viewModel.minSize) {
                    ForEach(DuplicateMinSize.allCases) { size in
                        Text(size.label).tag(size)
                    }
                }
                .labelsHidden()
                .frame(width: 96)
                .onChange(of: viewModel.minSize) { _ in
                    viewModel.startScan()
                }
            }

            Divider().frame(height: 16)

            HStack(spacing: 6) {
                Text("智能保留:")
                    .font(.system(size: 11.5))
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
                .font(.system(size: 11.5, weight: .medium))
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
                        .font(.system(size: 15, weight: .semibold))
                    Text("当前扫描范围内没有内容完全相同的文件副本")
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(viewModel.groups) { group in
                            duplicateGroupCard(group)
                        }
                    }
                    .padding(16)
                }
            }
        }
    }

    private func duplicateGroupCard(_ group: DuplicateGroup) -> some View {
        let allSelected = !group.files.isEmpty && group.files.allSatisfy(\.isSelected)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "doc.on.doc.fill")
                    .font(.system(size: 12))
                    .foregroundColor(allSelected ? .red : .cyan)
                Text(group.displayName)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                ApplePillBadge(text: "\(group.files.count) 份", tint: .cyan)
                if allSelected {
                    ApplePillBadge(text: "将删除全部副本", tint: .red)
                }
                Spacer()
                Text("单份 \(ByteFormatter.formatBytes(group.fileSizeBytes)) · 可省 \(ByteFormatter.formatBytes(group.reclaimableBytes))")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundColor(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(allSelected ? Color.red.opacity(0.08) : Color.primary.opacity(0.03))

            Divider().opacity(0.45)

            VStack(spacing: 0) {
                ForEach(group.files) { file in
                    let isHovered = hoveredFileID == file.id
                    HStack(spacing: 10) {
                        Button {
                            viewModel.toggleFileSelection(groupID: group.id, fileID: file.id)
                        } label: {
                            Image(systemName: file.isSelected ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 15))
                                .foregroundColor(file.isSelected ? .red : .secondary.opacity(0.5))
                        }
                        .buttonStyle(.plain)

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(file.fileName)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .lineLimit(1)
                                if !file.isSelected {
                                    ApplePillBadge(text: "保留", tint: .green)
                                } else {
                                    ApplePillBadge(text: "移至废纸篓", tint: .red)
                                }
                            }
                            Text(file.directoryPath)
                                .font(.system(size: 10.5))
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }

                        Spacer(minLength: 8)

                        Text(Self.dateFormatter.string(from: file.modifiedDate))
                            .font(.system(size: 10.5))
                            .monospacedDigit()
                            .foregroundColor(.secondary)

                        Button {
                            QuickLookCoordinator.shared.preview(path: file.path)
                        } label: {
                            Image(systemName: "eye")
                                .font(.system(size: 11))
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
                                .font(.system(size: 11))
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
                            ? Color.red.opacity(isHovered ? 0.08 : 0.04)
                            : (isHovered ? Color.primary.opacity(0.04) : Color.clear)
                    )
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
                        .strokeBorder(
                            allSelected ? Color.red.opacity(0.45) : Color.primary.opacity(0.08),
                            lineWidth: allSelected ? 1.2 : 0.8
                        )
                )
        )
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    private var bottomBar: some View {
        HStack(spacing: 10) {
            Button("取消全选") {
                viewModel.deselectAll()
            }
            .font(.system(size: 12, weight: .medium))
            .buttonStyle(AppleSecondaryButtonStyle(horizontalPadding: 12, verticalPadding: 6))
            .disabled(viewModel.selectedCount == 0 || viewModel.isTrashing)

            Button("恢复智能推荐") {
                viewModel.applyStrategy(viewModel.keepStrategy)
            }
            .font(.system(size: 12, weight: .medium))
            .buttonStyle(AppleSecondaryButtonStyle(horizontalPadding: 12, verticalPadding: 6))
            .disabled(viewModel.groups.isEmpty || viewModel.isTrashing)

            if viewModel.fullySelectedGroupCount > 0 {
                ApplePillBadge(text: "含 \(viewModel.fullySelectedGroupCount) 组全删风险", tint: .red)
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 1) {
                Text("已选 \(viewModel.selectedCount) 个副本")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                Text(ByteFormatter.formatBytes(viewModel.selectedBytes))
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .monospacedDigit()
            }

            Button {
                showTrashConfirm = true
            } label: {
                Text(viewModel.isTrashing ? "正在处理..." : "移至废纸篓")
                    .font(.system(size: 13, weight: .semibold))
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
