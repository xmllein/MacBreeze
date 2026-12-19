import AppKit
import CoreKit
import DesignKit
import JunkCleanKit
import SwiftUI

/// Full list of what cleaning one Smart Scan rule will delete. Smart Scan deletes without the
/// Trash, so before cleaning the user can see every item and keep any of them.
struct RuleItemsSheet: View {
    @ObservedObject var viewModel: MainViewModel
    let result: RuleScanResult
    let onClose: () -> Void

    @State private var entries: [ScannedEntry]?
    @State private var searchText = ""

    private var filteredEntries: [ScannedEntry] {
        guard let entries else { return [] }
        let query = searchText.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return entries }
        return entries.filter { $0.path.localizedCaseInsensitiveContains(query) }
    }

    private var keptCount: Int {
        viewModel.excludedCount(forRule: result.id)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().opacity(0.6)
            content
            Divider().opacity(0.6)
            footer
        }
        .frame(width: 640, height: 520)
        // Keeping or removing items applies at once, so Esc closes like 完成 does.
        .closesOnEscape(onClose)
        .task(id: result.id) {
            let rule = result.rule
            let loaded = await Task.detached(priority: .userInitiated) {
                JunkCleaner.itemsToRemove(for: rule)
            }.value
            entries = loaded
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(result.rule.displayName)
                    .font(.app(.headline, weight: .semibold))
                ApplePillBadge(
                    text: result.rule.riskLevel.badgeText,
                    tint: result.rule.riskLevel == .cautious ? .orange : .green
                )
                Spacer()
            }
            Text("勾选的项目会在清理时直接删除，不进废纸篓。取消勾选就会保留它。")
                .font(.app(.caption))
                .foregroundColor(.secondary)
            if result.rule.requiresRoot {
                Text("这是系统级位置，部分内容 MacBreeze 自己没有权限读取，清单可能不完整；清理时由特权助手删除。")
                    .font(.app(.caption))
                    .foregroundColor(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            TextField("搜索路径", text: $searchText)
                .textFieldStyle(.roundedBorder)
                .font(.app(.body))
        }
        .padding(.horizontal, 18)
        .padding(.top, 16)
        .padding(.bottom, 12)
    }

    @ViewBuilder
    private var content: some View {
        if entries == nil {
            VStack(spacing: 10) {
                ProgressView()
                Text("正在列出要删除的项目…")
                    .font(.app(.body))
                    .foregroundColor(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if filteredEntries.isEmpty {
            Text(searchText.isEmpty ? "这条规则现在没有可删除的项目了。" : "没有匹配的路径。")
                .font(.app(.body))
                .foregroundColor(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(filteredEntries) { entry in
                        entryRow(entry)
                        Divider().opacity(0.3).padding(.leading, 44)
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }

    private func entryRow(_ entry: ScannedEntry) -> some View {
        let kept = viewModel.isExcluded(path: entry.path, ruleID: result.id)
        return HStack(spacing: 10) {
            RemovalCheckbox(name: URL(fileURLWithPath: entry.path).lastPathComponent, isSelected: !kept, isDisabled: viewModel.isCleaning) {
                viewModel.setKept(!kept, entry: entry, ruleID: result.id)
            }
            Image(systemName: entry.isDirectory ? "folder.fill" : "doc.fill")
                .font(.app(.caption))
                .foregroundColor(.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(URL(fileURLWithPath: entry.path).lastPathComponent)
                    .font(.app(.body, weight: .medium))
                    .foregroundColor(kept ? .secondary : .primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(entry.path)
                    .font(.app(.caption2))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(entry.path)
            }
            Spacer(minLength: 8)
            if kept {
                Text("保留")
                    .font(.app(.caption2, weight: .medium))
                    .foregroundColor(.secondary)
            }
            Text(ByteFormatter.formatBytes(entry.sizeBytes))
                .font(.app(.caption, design: .rounded))
                .monospacedDigit()
                .foregroundColor(kept ? .secondary : .primary)
                .frame(minWidth: 64, alignment: .trailing)
            Button {
                QuickLookCoordinator.shared.preview(path: entry.path)
            } label: {
                Image(systemName: "eye")
                    .font(.app(.caption2))
                    .foregroundColor(.secondary)
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("快速预览 (空格)")
            .accessibilityLabel("快速预览")
            Button {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: entry.path)])
            } label: {
                Image(systemName: "magnifyingglass")
                    .font(.app(.caption2))
                    .foregroundColor(.secondary)
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("在访达中显示")
            .accessibilityLabel("在访达中显示")
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .onTapGesture {
            guard !viewModel.isCleaning else { return }
            viewModel.setKept(!kept, entry: entry, ruleID: result.id)
        }
        .onHover { hovering in
            if hovering {
                QuickLookCoordinator.shared.activePreviewPath = entry.path
            } else if QuickLookCoordinator.shared.activePreviewPath == entry.path {
                QuickLookCoordinator.shared.activePreviewPath = nil
            }
        }
        .fileContextMenu(path: entry.path)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("将删除 \(ByteFormatter.formatBytes(viewModel.bytesToRemove(for: result)))")
                    .font(.app(.body, weight: .semibold))
                    .monospacedDigit()
                Text(keptCount > 0 ? "已保留 \(keptCount) 项（\(ByteFormatter.formatBytes(viewModel.excludedBytes(forRule: result.id)))）" : "全部删除")
                    .font(.app(.caption))
                    .monospacedDigit()
                    .foregroundColor(.secondary)
            }
            Spacer()
            Button(searchText.isEmpty ? "全部保留" : "保留搜索结果") {
                viewModel.setKept(true, entries: filteredEntries, ruleID: result.id)
            }
            .font(.app(.body, weight: .medium))
            .buttonStyle(AppleSecondaryButtonStyle(horizontalPadding: 12, verticalPadding: 6))
            .disabled(filteredEntries.isEmpty || viewModel.isCleaning)

            Button(searchText.isEmpty ? "全部删除" : "删除搜索结果") {
                viewModel.setKept(false, entries: filteredEntries, ruleID: result.id)
            }
            .font(.app(.body, weight: .medium))
            .buttonStyle(AppleSecondaryButtonStyle(horizontalPadding: 12, verticalPadding: 6))
            .disabled(filteredEntries.isEmpty || viewModel.isCleaning)

            Button("完成", action: onClose)
                .font(.app(.body, weight: .semibold))
                .buttonStyle(ApplePrimaryButtonStyle(horizontalPadding: 16, verticalPadding: 6))
                .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }
}
