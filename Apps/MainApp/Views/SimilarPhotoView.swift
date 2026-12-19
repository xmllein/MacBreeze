import AppKit
import CoreKit
import DesignKit
import ImageIO
import SimilarPhotoKit
import SwiftUI

@MainActor
final class SimilarPhotoViewModel: ObservableObject {
    @Published var sensitivity: SimilaritySensitivity = .balanced
    @Published var customRootPath: String?
    @Published var isScanning = false
    @Published var currentScanPath = ""
    @Published var scannedPhotos = 0
    @Published var totalCandidates = 0
    @Published private(set) var wasCancelled = false
    /// False until the user starts the first scan; the page waits for them instead of scanning on open.
    @Published private(set) var hasStarted = false
    @Published var groups: [SimilarPhotoGroup] = []
    @Published var isTrashing = false
    @Published var bannerMessage: String?
    @Published var bannerKind: StatusBannerKind = .success
    /// The last batch moved to the Trash, offered back on the banner.
    @Published var trashUndo: TrashUndoOffer?
    @Published private(set) var isRestoring = false
    /// The groups as they were before the last batch went to the Trash, to rebuild them when
    /// the files are put back.
    private var groupsBeforeTrash: [SimilarPhotoGroup] = []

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

    var scanScopeLabel: String {
        if let custom = customRootPath {
            return (custom as NSString).lastPathComponent
        }
        return String(localized: "照片/桌面/下载")
    }

    func pickCustomFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = String(localized: "选择照片目录")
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
        currentScanPath = String(localized: "正在扫描照片并计算离线感知哈希...")
        scannedPhotos = 0
        totalCandidates = 0
        wasCancelled = false
        groups = []
        bannerMessage = nil
        trashUndo = nil

        let roots = customRootPath.map { [$0] }
        let scanner = SimilarPhotoScanner(scanRoots: roots, sensitivity: sensitivity)

        scanTask = Task {
            for await progress in scanner.scan() {
                if Task.isCancelled { break }
                self.currentScanPath = progress.currentPath
                self.scannedPhotos = progress.scannedPhotos
                self.totalCandidates = progress.totalCandidates
                if progress.isFinished {
                    self.groups = progress.groups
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

    func togglePhotoSelection(groupID: String, photoID: String) {
        guard let gIdx = groups.firstIndex(where: { $0.id == groupID }),
              let pIdx = groups[gIdx].photos.firstIndex(where: { $0.id == photoID })
        else { return }
        if isLastKept(groupID: groupID, photoID: photoID) {
            bannerKind = .warning
            bannerMessage = String(localized: "每组相似照片至少要保留一张，请先把另一张改为保留再标记这一张。")
            return
        }
        groups[gIdx].photos[pIdx].isSelected.toggle()
    }

    /// True when `photoID` is the only photo still kept in its group, so marking it would
    /// move the whole group to the Trash.
    func isLastKept(groupID: String, photoID: String) -> Bool {
        guard let group = groups.first(where: { $0.id == groupID }),
              let photo = group.photos.first(where: { $0.id == photoID }),
              !photo.isSelected
        else { return false }
        return group.photos.filter { !$0.isSelected }.count <= 1
    }

    func selectRecommended() {
        for idx in groups.indices {
            groups[idx].selectBestShotToKeep()
        }
    }

    func deselectAll() {
        for gIdx in groups.indices {
            for pIdx in groups[gIdx].photos.indices {
                groups[gIdx].photos[pIdx].isSelected = false
            }
        }
    }

    func trashSelectedPhotos() {
        // Never trash a whole group, even if a selection slipped past `togglePhotoSelection`.
        let selected = groups
            .filter { $0.photos.contains { !$0.isSelected } }
            .flatMap { $0.photos.filter(\.isSelected) }
        guard !selected.isEmpty, !isTrashing else { return }
        isTrashing = true
        groupsBeforeTrash = groups
        Task.detached(priority: .userInitiated) {
            let summary = SimilarPhotoScanner.trashPhotos(selected)
            await MainActor.run { [weak self] in
                guard let self else { return }
                let failedSet = Set(summary.failedPaths)
                let removedIDs = Set(selected.map(\.id).filter { !failedSet.contains($0) })

                for idx in self.groups.indices {
                    self.groups[idx].photos.removeAll { removedIDs.contains($0.id) }
                }
                self.groups.removeAll { $0.photos.count <= 1 }
                self.isTrashing = false
                let message: String
                if summary.failedPaths.isEmpty {
                    self.bannerKind = .success
                    message = String(localized: "已将 \(summary.removedCount) 张相似照片移至废纸篓，共释放 \(ByteFormatter.formatBytes(summary.freedBytes))")
                } else {
                    self.bannerKind = .warning
                    message = String(localized: "已移至废纸篓 \(summary.removedCount) 张照片，另有 \(summary.failedPaths.count) 张因权限受限未能移除")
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
                    for item in group.photos {
                        currentSelection[item.path] = item.isSelected
                    }
                }
                var rebuilt = self.groupsBeforeTrash
                for idx in rebuilt.indices {
                    rebuilt[idx].photos = rebuilt[idx].photos.compactMap { item -> SimilarPhotoItem? in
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
                self.groups = rebuilt.filter { $0.photos.count > 1 }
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

private struct PhotoCompareContext: Identifiable {
    let id = UUID()
    let groupID: String
    let initialRightPhotoID: String?
}

struct SimilarPhotoView: View {
    @ObservedObject var viewModel: SimilarPhotoViewModel
    @State private var showTrashConfirm = false
    @State private var compareContext: PhotoCompareContext?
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

            if viewModel.isScanning {
                scanningView
            } else if viewModel.wasCancelled {
                ScanCancelledView(onRescan: { viewModel.startScan() })
            } else if !viewModel.hasStarted {
                ScanStartView(
                    icon: "photo.on.rectangle.angled",
                    title: String(localized: "查找连拍和相似的照片"),
                    detail: String(localized: "在本机比对照片画面，把相似的照片归为一组，并推荐最清晰的一张保留。每组至少保留一张，选中的照片会移到废纸篓，可以恢复。\n\n只比对文件夹里的图片文件，不包括「照片」App 图库里的照片：那些照片请在「照片」App 里整理。"),
                    folders: [String(localized: "图片"), String(localized: "桌面"), String(localized: "下载")],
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
        .sheet(item: $compareContext) { ctx in
            PhotoGroupCompareSheet(
                viewModel: viewModel,
                groupID: ctx.groupID,
                initialRightPhotoID: ctx.initialRightPhotoID,
                onClose: { compareContext = nil }
            )
        }
        .confirmationDialog(
            "确认将 \(viewModel.selectedCount) 张相似照片移至废纸篓？",
            isPresented: $showTrashConfirm,
            titleVisibility: .visible
        ) {
            Button("移至废纸篓（可恢复）", role: .destructive) {
                viewModel.trashSelectedPhotos()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("预计释放 \(ByteFormatter.formatBytes(viewModel.selectedBytes))。每组至少保留一张，移除的照片可在废纸篓中恢复。")
        }
    }

    private var topHeader: some View {
        ModuleHeaderView(
            title: String(localized: "相似照片清理"),
            subtitle: String(localized: "找出连拍和相似的照片，推荐保留最清晰的一张")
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
        VStack(spacing: 14) {
            Spacer()
            LivelyScanRadarOrb(isScanning: true, isClean: false)
            Text("正在离线分析照片相似度...")
                .font(.app(.headline, weight: .semibold))
            if viewModel.totalCandidates > 0 {
                ProgressView(value: Double(viewModel.scannedPhotos), total: Double(viewModel.totalCandidates))
                    .frame(width: 280)
                Text("已分析 \(viewModel.scannedPhotos) / \(viewModel.totalCandidates) 张照片")
                    .font(.app(.body))
                    .monospacedDigit()
                    .foregroundColor(.secondary)
            }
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
                Text("匹配灵敏度:")
                    .font(.app(.caption))
                    .foregroundColor(.secondary)
                Picker("", selection: $viewModel.sensitivity) {
                    ForEach(SimilaritySensitivity.allCases) { sens in
                        Text(sens.title).tag(sens)
                    }
                }
                .labelsHidden()
                .frame(width: 168)
                .onChange(of: viewModel.sensitivity) { _ in
                    viewModel.startScan()
                }
            }

            Spacer()

            Text("共 \(viewModel.groups.count) 组相似照片 · 可释放 \(ByteFormatter.formatBytes(viewModel.totalReclaimableBytes))")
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
                    Image(systemName: "photo.stack")
                        .font(.system(size: 36))
                        .foregroundStyle(ApplePalette.mintGradient)
                    Text("未发现相似照片")
                        .font(.app(.headline, weight: .semibold))
                    Text("可尝试切换为「宽松」灵敏度，或选择包含连拍照片的文件夹。")
                        .font(.app(.body))
                        .foregroundColor(.secondary)
                    Text("「照片」App 图库里的照片不在扫描范围内。")
                        .font(.app(.caption))
                        .foregroundColor(.secondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 12) {
                            ForEach(viewModel.groups) { group in
                                photoGroupCard(group)
                            }
                        }
                        .padding(16)
                    }
                    .scrollsToKeyboardHighlight(proxy, highlightedPath: keyboard.highlightedPath)
                }
                .keyboardNavigableList(
                    id: "similar_photo",
                    rowPaths: viewModel.groups.flatMap { $0.photos.map(\.path) },
                    onReturn: { path in
                        guard let group = viewModel.groups.first(where: { $0.photos.contains { $0.path == path } }) else { return }
                        viewModel.togglePhotoSelection(groupID: group.id, photoID: path)
                    },
                    leftRightMove: true
                )
            }
        }
    }

    private func photoGroupCard(_ group: SimilarPhotoGroup) -> some View {
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "photo.on.rectangle.angled")
                    .font(.app(.body))
                    .foregroundColor(.purple)
                Text("\(group.photos.count) 张相似照片")
                    .font(.app(.callout, weight: .semibold))
                ApplePillBadge(text: String(localized: "相似度 \(group.similarityPercent)%"), tint: .purple)
                Spacer()
                Text("可释放 \(ByteFormatter.formatBytes(group.reclaimableBytes))")
                    .font(.app(.caption, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundColor(.secondary)

                Button {
                    compareContext = PhotoCompareContext(groupID: group.id, initialRightPhotoID: nil)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "rectangle.split.2x1")
                            .font(.app(.caption2, weight: .medium))
                        Text("大图对比")
                            .font(.app(.caption, weight: .medium))
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                }
                .buttonStyle(AppleSecondaryButtonStyle())
                .help("并排放大对比本组照片的清晰度与细节")
            }

            ScrollView(.horizontal, showsIndicators: group.photos.count > 4) {
                // Lazy, so a large group only loads the thumbnails in view.
                LazyHStack(spacing: 12) {
                    ForEach(group.photos) { photo in
                        photoTile(groupID: group.id, photo: photo)
                    }
                }
                // Room for the keyboard highlight ring drawn just outside each tile.
                .padding(.vertical, 4)
                .padding(.horizontal, 3)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.75))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.8)
                )
        )
    }

    private func photoTile(groupID: String, photo: SimilarPhotoItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topLeading) {
                AsyncPhotoThumbnail(path: photo.path)
                    .frame(width: 152, height: 108)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .opacity(photo.isSelected ? 0.7 : 1.0)

                HStack {
                    if photo.isRecommendedKeep {
                        Text("推荐保留")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2.5)
                            .background(Capsule().fill(Color.green.opacity(0.9)))
                    }
                    Spacer()
                    PhotoSelectionBadge(isSelected: photo.isSelected)
                }
                .padding(6)
            }
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(
                        photo.isSelected ? Color.accentColor : (photo.isRecommendedKeep ? Color.green.opacity(0.65) : Color.clear),
                        lineWidth: 2
                    )
            )
            .padding(3)
            .keyboardHighlight(keyboard.highlightedPath == photo.path, cornerRadius: 10)
            .padding(-3)
            .id(photo.path)
            .contentShape(Rectangle())
            .onTapGesture(count: 2) {
                compareContext = PhotoCompareContext(groupID: groupID, initialRightPhotoID: photo.id)
            }
            .onTapGesture {
                keyboard.highlight(photo.path)
                viewModel.togglePhotoSelection(groupID: groupID, photoID: photo.id)
            }
            .onHover { hovering in
                if hovering {
                    QuickLookCoordinator.shared.activePreviewPath = photo.path
                } else if QuickLookCoordinator.shared.activePreviewPath == photo.path {
                    QuickLookCoordinator.shared.activePreviewPath = nil
                }
            }
            .fileContextMenu(path: photo.path)

            HStack(spacing: 4) {
                Text(photo.fileName)
                    .font(.app(.caption, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 2)
                Button {
                    compareContext = PhotoCompareContext(groupID: groupID, initialRightPhotoID: photo.id)
                } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 9.5))
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
                .help("大图对比")
                .accessibilityLabel("大图对比")

                Button {
                    QuickLookCoordinator.shared.preview(path: photo.path)
                } label: {
                    Image(systemName: "eye")
                        .font(.app(.caption2))
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
                .help("快速预览 (空格)")
                .accessibilityLabel("快速预览")

                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: photo.path)])
                } label: {
                    Image(systemName: "magnifyingglass")
                        .font(.app(.caption2))
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
                .help("在访达中显示")
                .accessibilityLabel("在访达中显示")
            }

            Text("\(photo.resolutionText) · \(ByteFormatter.formatBytes(photo.sizeBytes))")
                .font(.app(.caption2))
                .monospacedDigit()
                .foregroundColor(.secondary)
                .lineLimit(1)
        }
        .frame(width: 152)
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
                viewModel.selectRecommended()
            }
            .font(.app(.body, weight: .medium))
            .buttonStyle(AppleSecondaryButtonStyle(horizontalPadding: 12, verticalPadding: 6))
            .disabled(viewModel.groups.isEmpty || viewModel.isTrashing)

            Spacer()

            VStack(alignment: .trailing, spacing: 1) {
                Text("已选 \(viewModel.selectedCount) 张照片")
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

private struct PhotoGroupCompareSheet: View {
    @ObservedObject var viewModel: SimilarPhotoViewModel
    let groupID: String
    let initialRightPhotoID: String?
    let onClose: () -> Void

    @State private var leftPhotoID: String?
    @State private var rightPhotoID: String?

    private static let dateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateStyle = .short
        df.timeStyle = .medium
        return df
    }()

    private var group: SimilarPhotoGroup? {
        viewModel.groups.first(where: { $0.id == groupID })
    }

    var body: some View {
        VStack(spacing: 0) {
            if let group {
                let leftPhoto = resolveLeftPhoto(in: group)
                let rightPhoto = resolveRightPhoto(in: group, excluding: leftPhoto?.id)

                // Sheet Top Header
                HStack(spacing: 10) {
                    Image(systemName: "rectangle.split.2x1")
                        .font(.app(.callout, weight: .semibold))
                        .foregroundColor(.purple)
                    Text("相似照片并排对比")
                        .font(.app(.headline, weight: .semibold))
                    ApplePillBadge(text: String(localized: "相似度 \(group.similarityPercent)%"), tint: .purple)
                    ApplePillBadge(text: String(localized: "共 \(group.photos.count) 张"), tint: .secondary)
                    Spacer()
                    Button("完成") {
                        onClose()
                    }
                    .font(.app(.body, weight: .semibold))
                    .buttonStyle(ApplePrimaryButtonStyle(horizontalPadding: 16, verticalPadding: 6))
                    .keyboardShortcut(.defaultAction)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .background(Color(nsColor: .underPageBackgroundColor).opacity(0.7))

                Divider().opacity(0.6)

                // 2-Up Side-by-Side Comparison Stage
                HStack(spacing: 14) {
                    if let leftPhoto {
                        comparePane(
                            roleLabel: String(localized: "基准参考"),
                            photo: leftPhoto,
                            peer: rightPhoto,
                            groupID: group.id
                        )
                    }
                    if let rightPhoto {
                        comparePane(
                            roleLabel: String(localized: "对比照片"),
                            photo: rightPhoto,
                            peer: leftPhoto,
                            groupID: group.id
                        )
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                Divider().opacity(0.5)

                // Filmstrip Switcher
                ScrollView(.horizontal, showsIndicators: group.photos.count > 6) {
                    LazyHStack(spacing: 10) {
                        ForEach(group.photos) { photo in
                            let isLeft = photo.id == leftPhoto?.id
                            let isRight = photo.id == rightPhoto?.id
                            VStack(spacing: 4) {
                                ZStack(alignment: .topTrailing) {
                                    AsyncPhotoThumbnail(path: photo.path, maxPixelSize: 240)
                                        .frame(width: 96, height: 68)
                                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

                                    if photo.isRecommendedKeep {
                                        Text("最佳")
                                            .font(.system(size: 8.5, weight: .bold))
                                            .foregroundColor(.white)
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 2)
                                            .background(Capsule().fill(Color.green.opacity(0.9)))
                                            .padding(4)
                                    } else if photo.isSelected {
                                        Image(systemName: "trash.circle.fill")
                                            .font(.app(.callout))
                                            .foregroundColor(.red)
                                            .background(Circle().fill(Color.white))
                                            .padding(4)
                                    }
                                }
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .strokeBorder(
                                            isRight ? Color.accentColor : (isLeft ? Color.green : Color.clear),
                                            lineWidth: (isLeft || isRight) ? 2 : 0
                                        )
                                )

                                Text(isLeft ? String(localized: "基准") : (isRight ? String(localized: "对比中") : photo.fileName))
                                    .font(.system(size: 9.5, weight: (isLeft || isRight) ? .semibold : .regular))
                                    .foregroundColor(isRight ? .accentColor : (isLeft ? .green : .secondary))
                                    .lineLimit(1)
                                    .frame(width: 96)
                            }
                            .contentShape(Rectangle())
                            .onTapGesture {
                                if photo.id != leftPhoto?.id {
                                    rightPhotoID = photo.id
                                }
                            }
                            .contextMenu {
                                Button("设为左侧基准") {
                                    if photo.id == rightPhoto?.id {
                                        rightPhotoID = leftPhoto?.id
                                    }
                                    leftPhotoID = photo.id
                                }
                                Button("设为右侧对比") {
                                    if photo.id == leftPhoto?.id {
                                        leftPhotoID = rightPhoto?.id
                                    }
                                    rightPhotoID = photo.id
                                }
                                Divider()
                                Button("快速预览 (空格)") {
                                    QuickLookCoordinator.shared.preview(path: photo.path)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                }
                .background(Color(nsColor: .underPageBackgroundColor).opacity(0.45))
            } else {
                VStack(spacing: 10) {
                    Text("该照片组已更新")
                        .foregroundColor(.secondary)
                    Button("关闭") { onClose() }
                        .buttonStyle(AppleSecondaryButtonStyle(horizontalPadding: 14, verticalPadding: 6))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(width: 860, height: 590)
        .closesOnEscape(onClose)
        .onAppear {
            guard let group else { return }
            let defaultLeft = group.photos.first(where: \.isRecommendedKeep) ?? group.photos.first
            leftPhotoID = defaultLeft?.id
            if let initial = initialRightPhotoID, initial != defaultLeft?.id {
                rightPhotoID = initial
            } else {
                rightPhotoID = group.photos.first(where: { $0.id != defaultLeft?.id })?.id
            }
        }
    }

    private func resolveLeftPhoto(in group: SimilarPhotoGroup) -> SimilarPhotoItem? {
        if let id = leftPhotoID, let found = group.photos.first(where: { $0.id == id }) {
            return found
        }
        return group.photos.first(where: \.isRecommendedKeep) ?? group.photos.first
    }

    private func resolveRightPhoto(in group: SimilarPhotoGroup, excluding leftID: String?) -> SimilarPhotoItem? {
        if let id = rightPhotoID, id != leftID, let found = group.photos.first(where: { $0.id == id }) {
            return found
        }
        return group.photos.first(where: { $0.id != leftID }) ?? group.photos.first
    }

    private func comparePane(
        roleLabel: String,
        photo: SimilarPhotoItem,
        peer: SimilarPhotoItem?,
        groupID: String
    ) -> some View {
        let isSharperThanPeer = peer.map { photo.sharpnessScore > $0.sharpnessScore + 5 } ?? false
        let isHigherResThanPeer = peer.map { photo.pixelCount > $0.pixelCount } ?? false
        let isLastKept = viewModel.isLastKept(groupID: groupID, photoID: photo.id)

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                ApplePillBadge(text: roleLabel, tint: roleLabel == String(localized: "基准参考") ? .green : .blue)
                if photo.isRecommendedKeep {
                    ApplePillBadge(text: String(localized: "智能推荐保留"), tint: .green)
                }
                if isSharperThanPeer {
                    ApplePillBadge(text: String(localized: "更清晰"), tint: .teal)
                }
                if isHigherResThanPeer {
                    ApplePillBadge(text: String(localized: "更高分辨率"), tint: .indigo)
                }
                Spacer()
                Button {
                    QuickLookCoordinator.shared.preview(path: photo.path)
                } label: {
                    Image(systemName: "eye")
                        .font(.app(.caption))
                        .foregroundColor(.secondary)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(Color.primary.opacity(0.06)))
                }
                .buttonStyle(.plain)
                .help("在系统 Quick Look 中放大查看")

                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: photo.path)])
                } label: {
                    Image(systemName: "folder")
                        .font(.app(.caption))
                        .foregroundColor(.secondary)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(Color.primary.opacity(0.06)))
                }
                .buttonStyle(.plain)
                .help("在访达中显示")
            }

            AsyncPhotoThumbnail(path: photo.path, maxPixelSize: 1200, contentMode: .fit)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.black.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(
                            photo.isSelected ? Color.red.opacity(0.75) : Color.green.opacity(0.55),
                            lineWidth: 2
                        )
                )

            VStack(alignment: .leading, spacing: 4) {
                Text(photo.fileName)
                    .font(.app(.body, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)

                HStack(spacing: 10) {
                    Label(photo.resolutionText, systemImage: "aspectratio")
                    Label(ByteFormatter.formatBytes(photo.sizeBytes), systemImage: "internaldrive")
                    Label(String(localized: "清晰度 \(Int(photo.sharpnessScore.rounded()))"), systemImage: "sparkles")
                }
                .font(.app(.caption2, design: .rounded))
                .monospacedDigit()
                .foregroundColor(.secondary)

                Text("修改时间：\(Self.dateFormatter.string(from: photo.modifiedDate))")
                    .font(.app(.caption2))
                    .foregroundColor(.secondary.opacity(0.85))
            }

            Button {
                viewModel.togglePhotoSelection(groupID: groupID, photoID: photo.id)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: photo.isSelected ? "arrow.uturn.backward.circle.fill" : "trash.circle.fill")
                        .font(.app(.callout))
                    Text(
                        photo.isSelected
                            ? String(localized: "已标记移至废纸篓（点击改为保留）")
                            : (isLastKept ? String(localized: "本组仅剩这一张保留，不能移除") : String(localized: "当前保留（点击标记移至废纸篓）"))
                    )
                    .font(.app(.body, weight: .semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 7)
                .foregroundColor(photo.isSelected ? .red : .green)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill((photo.isSelected ? Color.red : Color.green).opacity(0.11))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder((photo.isSelected ? Color.red : Color.green).opacity(0.28), lineWidth: 0.8)
                        )
                )
            }
            .buttonStyle(.plain)
            .disabled(isLastKept)
            .opacity(isLastKept ? 0.6 : 1.0)
            .help(isLastKept ? "每组至少保留一张照片" : "")
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.8))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.8)
                )
        )
    }
}

private struct AsyncPhotoThumbnail: View {
    let path: String
    var maxPixelSize: Int = 320
    var contentMode: ContentMode = .fill
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            Rectangle().fill(Color.primary.opacity(0.06))
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
            } else {
                Image(systemName: "photo")
                    .font(.app(.title))
                    .foregroundColor(.secondary.opacity(0.5))
            }
        }
        .task(id: "\(path)#\(maxPixelSize)") {
            let targetPath = path
            let pixelLimit = maxPixelSize
            let loadedCG: CGImage? = await Task.detached(priority: .utility) {
                autoreleasepool {
                    let url = URL(fileURLWithPath: targetPath)
                    guard let src = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
                    let opts: [CFString: Any] = [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceThumbnailMaxPixelSize: pixelLimit,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                    ]
                    return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
                }
            }.value
            if let cg = loadedCG {
                self.image = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
            }
        }
    }
}
