import AppKit
import CoreKit
import DesignKit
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
    /// The app each item belongs to (item id → `.app` path), for its icon. Items with no
    /// app found keep the generic badge.
    @Published var appBundlePaths: [String: String] = [:]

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
            var paths: [String: String] = [:]
            for item in scanned {
                if let appPath = StartupItemAppResolver.appBundlePath(for: item) {
                    paths[item.id] = appPath
                }
            }
            let resolved = paths
            await MainActor.run { [weak self] in
                self?.items = scanned
                self?.appBundlePaths = resolved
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
                ? String(localized: "已启用「\(item.displayName)」开机自启")
                : String(localized: "已禁用「\(item.displayName)」开机自启（配置保留，可随时恢复）")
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
            bannerMessage = String(localized: "已将「\(item.displayName)」启动配置文件移至废纸篓")
        } catch {
            bannerKind = .error
            bannerMessage = error.localizedDescription
        }
    }
}

struct StartupManagerView: View {
    @ObservedObject var viewModel: StartupManagerViewModel
    @State private var pendingTrashItem: StartupItem?
    @State private var hoveredItemID: String?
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
                    onDismiss: { viewModel.bannerMessage = nil }
                )
            }

            filterBar
            Divider().opacity(0.45)

            if viewModel.isLoading {
                Spacer()
                ProgressView("正在读取开机启动项…")
                    .controlSize(.small)
                    .font(.app(.body))
                Spacer()
            } else if viewModel.filteredItems.isEmpty {
                Spacer()
                VStack(spacing: 8) {
                    Image(systemName: "power.circle")
                        .font(.system(size: 32))
                        .foregroundColor(.secondary.opacity(0.6))
                    Text("当前分类下没有检测到第三方启动项")
                        .font(.app(.callout))
                        .foregroundColor(.secondary)
                }
                Spacer()
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 5) {
                            ForEach(viewModel.filteredItems) { item in
                                startupRow(item)
                                    .id(item.plistPath)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                    }
                    .scrollsToKeyboardHighlight(proxy, highlightedPath: keyboard.highlightedPath)
                }
                // Arrow keys and Space preview only: switching an item on or off stays a click.
                .keyboardNavigableList(
                    id: "startup",
                    rowPaths: viewModel.filteredItems.map(\.plistPath)
                )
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
            Text("这个启动项会立即停止，开机时也不再自动运行。它的配置文件将移至废纸篓，可以从废纸篓恢复。")
        }
    }

    private var topHeader: some View {
        ModuleHeaderView(
            title: String(localized: "开机启动项"),
            subtitle: String(localized: "共发现 \(viewModel.items.count) 项 · 其中 \(viewModel.enabledCount) 项处于启用状态")
        ) {
            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass")
                    .font(.app(.caption))
                    .foregroundColor(.secondary)
                TextField("搜索启动项...", text: $viewModel.searchText)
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
                    .font(.app(.body, weight: .medium))
                    .padding(6)
            }
            .buttonStyle(AppleSecondaryButtonStyle())
            .help("刷新启动项列表")
            .accessibilityLabel("刷新启动项列表")
        }
    }

    private var filterBar: some View {
        HStack(spacing: 8) {
            scopeChip(nil, title: String(localized: "全部 (\(viewModel.items.count))"))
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
                .font(.app(.caption, weight: isSelected ? .semibold : .medium))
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
            if let appPath = viewModel.appBundlePaths[item.id] {
                Image(nsImage: DownsampledAppIconCache.shared.icon(forFile: appPath, pointSize: 34))
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 34, height: 34)
                    .saturation(item.isEnabled ? 1 : 0)
                    .opacity(item.isEnabled ? 1 : 0.6)
                    .help(appPath)
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill((item.isEnabled ? Color.orange : Color.secondary).opacity(0.14))
                        .frame(width: 34, height: 34)
                    Image(systemName: item.isEditable ? "power.circle.fill" : "lock.shield.fill")
                        .font(.app(.headline))
                        .foregroundColor(item.isEnabled ? .orange : .secondary)
                }
            }

            VStack(alignment: .leading, spacing: 2.5) {
                HStack(spacing: 6) {
                    Text(item.displayName)
                        .font(.app(.callout, weight: .semibold))
                        .lineLimit(1)
                    ApplePillBadge(text: item.scope.displayName, tint: item.isEditable ? .blue : .secondary)
                    if item.keepAlive {
                        ApplePillBadge(text: String(localized: "常驻"), tint: .orange)
                    }
                }
                Text(item.label)
                    .font(.app(.caption))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            Button {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.plistPath)])
            } label: {
                Image(systemName: "magnifyingglass")
                    .font(.app(.caption))
                    .foregroundColor(.secondary)
            }
            .buttonStyle(.plain)
            .help("在访达中定位配置文件")
            .accessibilityLabel("在访达中定位配置文件")

            if item.isEditable {
                Button {
                    pendingTrashItem = item
                } label: {
                    Image(systemName: "trash")
                        .font(.app(.caption))
                        .foregroundColor(.red.opacity(0.8))
                }
                .buttonStyle(.plain)
                .help("移至废纸篓")
                .accessibilityLabel("移至废纸篓")

                // Named after the item for VoiceOver; the row draws the name on the left.
                Toggle(item.displayName, isOn: Binding(
                    get: { item.isEnabled },
                    set: { viewModel.toggleEnabled(for: item, enabled: $0) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
            } else {
                ApplePillBadge(text: item.isEnabled ? String(localized: "系统启用") : String(localized: "已禁用"), tint: item.isEnabled ? .green : .secondary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isHovered ? Color.primary.opacity(0.055) : Color.primary.opacity(0.028))
        )
        .keyboardHighlight(keyboard.highlightedPath == item.plistPath, cornerRadius: 10)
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

/// Finds the app a launch agent or daemon belongs to, so its row can show that app's icon
/// instead of a generic badge.
enum StartupItemAppResolver {
    static func appBundlePath(for item: StartupItem) -> String? {
        // The program usually lives inside its app, e.g.
        // /Applications/Foo.app/Contents/Library/LaunchServices/helper.
        if let executable = item.executablePath, let bundle = outermostAppBundle(in: executable) {
            return bundle
        }
        // Agents registered with SMAppService keep their plist inside the app.
        if let bundle = outermostAppBundle(in: item.plistPath) {
            return bundle
        }
        // The key macOS itself uses to show an item under its app in Login Items.
        for bundleID in associatedBundleIdentifiers(plistPath: item.plistPath) {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
                return url.path
            }
        }
        // Labels often extend the app's bundle id (com.vendor.app.helper); try shorter
        // prefixes, but never fewer than three parts, so "com.vendor" alone never matches.
        var parts = item.label.split(separator: ".").map(String.init)
        while parts.count >= 3 {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: parts.joined(separator: ".")) {
                return url.path
            }
            parts.removeLast()
        }
        return nil
    }

    /// The first `.app` folder in `path`, so a helper app nested inside another app resolves
    /// to the app the user knows.
    private static func outermostAppBundle(in path: String) -> String? {
        let components = (path as NSString).pathComponents
        guard let index = components.firstIndex(where: { $0.lowercased().hasSuffix(".app") }) else {
            return nil
        }
        let bundle = NSString.path(withComponents: Array(components[...index]))
        return FileManager.default.fileExists(atPath: bundle) ? bundle : nil
    }

    private static func associatedBundleIdentifiers(plistPath: String) -> [String] {
        guard let data = FileManager.default.contents(atPath: plistPath),
              let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any]
        else {
            return []
        }
        if let single = plist["AssociatedBundleIdentifiers"] as? String {
            return [single]
        }
        return plist["AssociatedBundleIdentifiers"] as? [String] ?? []
    }
}
