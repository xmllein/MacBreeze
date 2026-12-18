import AppKit
import CoreKit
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
    @Published var selectedCategory: LargeFileCategory? = nil
    @Published var sortByDate = false
    @Published var isScanning = false
    @Published var currentScanPath = ""
    @Published var scannedFiles = 0
    @Published var foundCount = 0
    @Published private(set) var wasCancelled = false
    @Published var items: [LargeFileItem] = []
    @Published var isTrashing = false
    @Published var bannerMessage: String?
    @Published var bannerKind: StatusBannerKind = .success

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

    var totalBytes: UInt64 {
        items.reduce(0) { $0 &+ $1.sizeBytes }
    }

    func startScan() {
        scanTask?.cancel()
        isScanning = true
        currentScanPath = "正在扫描用户文件夹..."
        scannedFiles = 0
        foundCount = 0
        wasCancelled = false
        items = []
        listedThreshold = nil
        bannerMessage = nil

        let scanThreshold = threshold
        let scanner = LargeFileScanner(minSizeBytes: scanThreshold.rawValue)
        scanTask = Task {
            for await progress in scanner.scan() {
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
                if summary.failedPaths.isEmpty {
                    self.bannerKind = .success
                    self.bannerMessage = "已将 \(summary.removedCount) 个大文件移至废纸篓，共释放 \(ByteFormatter.formatBytes(summary.freedBytes))"
                } else {
                    self.bannerKind = .warning
                    self.bannerMessage = "已移至废纸篓 \(summary.removedCount) 个文件，另有 \(summary.failedPaths.count) 个文件因权限受限未能移除"
                }
            }
        }
    }
}

struct LargeFileCleanerView: View {
    @ObservedObject var viewModel: LargeFileCleanerViewModel
    let onBack: () -> Void
    @State private var showTrashConfirm = false
    @State private var hoveredItemID: String?

    private static let dateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateStyle = .medium
        df.timeStyle = .none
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
            } else if viewModel.wasCancelled {
                ScanCancelledView(onRescan: { viewModel.startScan() })
            } else {
                filterBar
                Divider().opacity(0.45)
                fileList
                Divider().opacity(0.55)
                bottomBar
            }
        }
        .onAppear {
            if viewModel.items.isEmpty && !viewModel.isScanning && !viewModel.wasCancelled {
                viewModel.startScan()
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
            Text("预计释放 \(ByteFormatter.formatBytes(viewModel.selectedBytes))。文件将安全移至废纸篓，不会直接永久销毁。")
        }
    }

    private var topHeader: some View {
        ModuleHeaderView(
            title: "大文件清理",
            subtitle: "扫描下载、桌面、文稿与媒体目录中的闲置大文件",
            onBack: onBack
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
                viewModel.startScan()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 12, weight: .medium))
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
                .font(.system(size: 15, weight: .semibold))
            Text("已检查 \(viewModel.scannedFiles) 个文件 · 已找到 \(viewModel.foundCount) 个大文件")
                .font(.system(size: 12.5, design: .rounded))
                .monospacedDigit()
                .foregroundColor(.accentColor)
            Text(viewModel.currentScanPath)
                .font(.system(size: 11))
                .foregroundColor(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: 520)

            Button("取消扫描") {
                viewModel.cancelScan()
            }
            .font(.system(size: 12.5, weight: .medium))
            .buttonStyle(AppleSecondaryButtonStyle(horizontalPadding: 16, verticalPadding: 7))
            .padding(.top, 4)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var filterBar: some View {
        HStack(spacing: 6) {
            categoryChip(nil, title: "全部 (\(viewModel.items.count))")
            ForEach(LargeFileCategory.allCases, id: \.self) { cat in
                let count = viewModel.items.filter { $0.category == cat }.count
                if count > 0 {
                    categoryChip(cat, title: "\(cat.displayName) (\(count))")
                }
            }

            Spacer()

            Button {
                viewModel.sortByDate.toggle()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.up.arrow.down").font(.system(size: 10))
                    Text(viewModel.sortByDate ? "按最早修改" : "按体积排序")
                        .font(.system(size: 11, weight: .medium))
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

    private func categoryChip(_ cat: LargeFileCategory?, title: String) -> some View {
        let isSelected = viewModel.selectedCategory == cat
        return Button {
            viewModel.selectedCategory = cat
        } label: {
            Text(title)
                .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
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
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundColor(.secondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(viewModel.filteredItems) { item in
                            fileRow(item)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }
            }
        }
    }

    private func fileRow(_ item: LargeFileItem) -> some View {
        let isHovered = hoveredItemID == item.id
        return HStack(spacing: 10) {
            RemovalCheckbox(isSelected: item.isSelected) {
                viewModel.toggleSelection(id: item.id)
            }

            Image(systemName: item.category.iconName)
                .font(.system(size: 14))
                .foregroundColor(.accentColor)
                .frame(width: 22)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.name)
                        .font(.system(size: 12.5, weight: .medium))
                        .lineLimit(1)
                    ApplePillBadge(text: item.category.displayName, tint: .secondary)
                }
                Text(item.path)
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 8)

            Text(Self.dateFormatter.string(from: item.modifiedDate))
                .font(.system(size: 11))
                .foregroundColor(.secondary)
                .frame(width: 86, alignment: .trailing)

            Text(ByteFormatter.formatBytes(item.sizeBytes))
                .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .frame(width: 78, alignment: .trailing)

            Button {
                QuickLookCoordinator.shared.preview(path: item.path)
            } label: {
                Image(systemName: "eye")
                    .font(.system(size: 11.5))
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
                    .font(.system(size: 11.5))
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
            viewModel.toggleSelection(id: item.id)
        }
        .fileContextMenu(path: item.path)
    }

    private var bottomBar: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("共发现 \(viewModel.items.count) 个大文件 · 总计 \(ByteFormatter.formatBytes(viewModel.totalBytes))")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.primary)
                Text("默认不自动勾选 · 悬停按空格键可快速预览，右键支持更多操作")
                    .font(.system(size: 10.5))
                    .foregroundColor(.secondary)
            }

            Spacer()

            if viewModel.selectedCount > 0 {
                Button("取消选择") {
                    viewModel.deselectAll()
                }
                .font(.system(size: 12, weight: .medium))
                .buttonStyle(AppleSecondaryButtonStyle(horizontalPadding: 12, verticalPadding: 6))
                .disabled(viewModel.isTrashing)
            }

            Button {
                showTrashConfirm = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "trash")
                        .font(.system(size: 12, weight: .semibold))
                    Text(
                        viewModel.isTrashing
                            ? "正在移至废纸篓..."
                            : (viewModel.selectedCount > 0
                                ? "移至废纸篓 (\(ByteFormatter.formatBytes(viewModel.selectedBytes)))"
                                : "请选择要清理的文件")
                    )
                    .font(.system(size: 12.5, weight: .semibold))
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
