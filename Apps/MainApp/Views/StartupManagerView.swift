import AppKit
import CoreKit
import StartupKit
import SwiftUI

@MainActor
final class StartupManagerViewModel: ObservableObject {
    @Published var items: [StartupItem] = []
    @Published var selectedScope: StartupScope? = nil
    @Published var searchText = ""
    @Published var isLoading = false
    @Published var bannerMessage: String?
    @Published var bannerKind: StatusBannerKind = .info

    private let manager = StartupManager()

    var filteredItems: [StartupItem] {
        let byScope = selectedScope.map { scope in items.filter { $0.scope == scope } } ?? items
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return byScope }
        return byScope.filter {
            $0.displayName.localizedCaseInsensitiveContains(q)
                || $0.label.localizedCaseInsensitiveContains(q)
        }
    }

    var enabledCount: Int {
        items.filter(\.isEnabled).count
    }

    func load() {
        guard !isLoading else { return }
        isLoading = true
        let mgr = manager
        Task.detached(priority: .userInitiated) {
            let scanned = mgr.scanAll()
            await MainActor.run { [weak self] in
                self?.items = scanned
                self?.isLoading = false
            }
        }
    }

    func toggleEnabled(for item: StartupItem, enabled: Bool) {
        do {
            let updated = try manager.setEnabled(enabled, for: item)
            if let idx = items.firstIndex(where: { $0.id == item.id }) {
                items[idx] = updated
            }
            bannerKind = .success
            bannerMessage = enabled
                ? "已启用「\(item.displayName)」开机自启"
                : "已禁用「\(item.displayName)」开机自启（配置保留，可随时恢复）"
        } catch {
            bannerKind = .error
            bannerMessage = error.localizedDescription
        }
    }

    func trashItem(_ item: StartupItem) {
        do {
            try manager.trashItem(item)
            items.removeAll { $0.id == item.id }
            bannerKind = .success
            bannerMessage = "已将「\(item.displayName)」启动配置文件移至废纸篓"
        } catch {
            bannerKind = .error
            bannerMessage = error.localizedDescription
        }
    }
}

struct StartupManagerView: View {
    @ObservedObject var viewModel: StartupManagerViewModel
    let onBack: () -> Void
    @State private var pendingTrashItem: StartupItem?
    @State private var hoveredItemID: String?

    var body: some View {
        VStack(spacing: 0) {
            topHeader
            Divider().opacity(0.6)

            if let msg = viewModel.bannerMessage {
                InlineStatusBanner(
                    message: msg,
                    kind: viewModel.bannerKind,
                    autoDismissSeconds: viewModel.bannerKind == .error ? nil : 4.5,
                    onDismiss: { viewModel.bannerMessage = nil }
                )
            }

            filterBar
            Divider().opacity(0.45)

            if viewModel.isLoading {
                Spacer()
                ProgressView("正在读取系统启动项与 LaunchAgents...")
                    .controlSize(.small)
                    .font(.system(size: 12))
                Spacer()
            } else if viewModel.filteredItems.isEmpty {
                Spacer()
                VStack(spacing: 8) {
                    Image(systemName: "power.circle")
                        .font(.system(size: 32))
                        .foregroundColor(.secondary.opacity(0.6))
                    Text("当前分类下没有检测到第三方启动项")
                        .font(.system(size: 13))
                        .foregroundColor(.secondary)
                }
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: 5) {
                        ForEach(viewModel.filteredItems) { item in
                            startupRow(item)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                }
            }
        }
        .onAppear {
            if viewModel.items.isEmpty {
                viewModel.load()
            }
        }
        .confirmationDialog(
            "移除启动项「\(pendingTrashItem?.displayName ?? "")」？",
            isPresented: Binding(
                get: { pendingTrashItem != nil },
                set: { if !$0 { pendingTrashItem = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("移至废纸篓", role: .destructive) {
                if let item = pendingTrashItem {
                    viewModel.trashItem(item)
                }
                pendingTrashItem = nil
            }
            Button("取消", role: .cancel) { pendingTrashItem = nil }
        } message: {
            Text("该启动项的 .plist 配置文件将移至废纸篓并立即停止后台自启。")
        }
    }

    private var topHeader: some View {
        ModuleHeaderView(
            title: "开机启动项管理",
            subtitle: "共发现 \(viewModel.items.count) 项 · 其中 \(viewModel.enabledCount) 项处于启用状态",
            onBack: onBack
        ) {
            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                TextField("搜索启动项...", text: $viewModel.searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                if !viewModel.searchText.isEmpty {
                    Button {
                        viewModel.searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("清空搜索")
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .frame(width: 176)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.primary.opacity(0.05))
            )

            Button {
                viewModel.load()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 12, weight: .medium))
                    .padding(6)
            }
            .buttonStyle(AppleSecondaryButtonStyle())
            .help("刷新启动项列表")
            .accessibilityLabel("刷新启动项列表")
        }
    }

    private var filterBar: some View {
        HStack(spacing: 8) {
            scopeChip(nil, title: "全部 (\(viewModel.items.count))")
            ForEach(StartupScope.allCases, id: \.self) { scope in
                let count = viewModel.items.filter { $0.scope == scope }.count
                scopeChip(scope, title: "\(scope.displayName) (\(count))")
            }
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
    }

    private func scopeChip(_ scope: StartupScope?, title: String) -> some View {
        let isSelected = viewModel.selectedScope == scope
        return Button {
            viewModel.selectedScope = scope
        } label: {
            Text(title)
                .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                .foregroundColor(isSelected ? .accentColor : .secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 4.5)
                .background(
                    Capsule().fill(isSelected ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.05))
                )
        }
        .buttonStyle(.plain)
    }

    private func startupRow(_ item: StartupItem) -> some View {
        let isHovered = hoveredItemID == item.id
        return HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill((item.isEnabled ? Color.orange : Color.secondary).opacity(0.14))
                    .frame(width: 34, height: 34)
                Image(systemName: item.isEditable ? "power.circle.fill" : "lock.shield.fill")
                    .font(.system(size: 16))
                    .foregroundColor(item.isEnabled ? .orange : .secondary)
            }

            VStack(alignment: .leading, spacing: 2.5) {
                HStack(spacing: 6) {
                    Text(item.displayName)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    ApplePillBadge(text: item.scope.displayName, tint: item.isEditable ? .blue : .secondary)
                    if item.keepAlive {
                        ApplePillBadge(text: "常驻", tint: .orange)
                    }
                }
                Text(item.label)
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            Button {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.plistPath)])
            } label: {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11.5))
                    .foregroundColor(.secondary)
            }
            .buttonStyle(.plain)
            .help("在访达中定位配置文件")

            if item.isEditable {
                Button {
                    pendingTrashItem = item
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 11.5))
                        .foregroundColor(.red.opacity(0.8))
                }
                .buttonStyle(.plain)
                .help("移至废纸篓")

                Toggle("", isOn: Binding(
                    get: { item.isEnabled },
                    set: { viewModel.toggleEnabled(for: item, enabled: $0) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
            } else {
                ApplePillBadge(text: item.isEnabled ? "系统启用" : "已禁用", tint: item.isEnabled ? .green : .secondary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isHovered ? Color.primary.opacity(0.055) : Color.primary.opacity(0.028))
        )
        .onHover { hovering in
            hoveredItemID = hovering ? item.id : (hoveredItemID == item.id ? nil : hoveredItemID)
            if hovering {
                QuickLookCoordinator.shared.activePreviewPath = item.plistPath
            } else if QuickLookCoordinator.shared.activePreviewPath == item.plistPath {
                QuickLookCoordinator.shared.activePreviewPath = nil
            }
        }
        .fileContextMenu(path: item.plistPath, canTrash: item.isEditable) {
            pendingTrashItem = item
        }
    }
}
