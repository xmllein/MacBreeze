import AppKit
import CoreKit
import DesignKit
import JunkCleanKit
import SwiftUI

struct ScanResultView: View {
    @ObservedObject var viewModel: MainViewModel
    @State private var collapsedCategories: Set<JunkCategory> = []
    @State private var expandedRuleIDs: Set<String> = []
    @State private var hoveredRuleID: String?
    @State private var showCleanConfirm = false
    @State private var itemsSheetResult: RuleScanResult?
    /// Categories whose rules that found nothing are listed one by one instead of folded.
    @State private var shownCleanCategories: Set<JunkCategory> = []

    var body: some View {
        VStack(spacing: 0) {
            topNavigationBar
            summaryHeaderCard
            Divider().opacity(0.6)
            resultsListArea
            Divider().opacity(0.6)
            stickyBottomBar
        }
        .alert(cleanConfirmTitle, isPresented: $showCleanConfirm) {
            Button("取消", role: .cancel) {}
            Button("永久删除", role: .destructive) {
                viewModel.startClean()
            }
        } message: {
            Text(cleanConfirmMessage)
        }
        .sheet(item: $itemsSheetResult) { result in
            RuleItemsSheet(viewModel: viewModel, result: result, onClose: { itemsSheetResult = nil })
        }
    }

    // MARK: - Top Navigation & Guided Stepper

    private var topNavigationBar: some View {
        ModuleHeaderView(
            title: String(localized: "智能扫描"),
            subtitle: isScanning ? String(localized: "正在查找可以清理的缓存和日志") : String(localized: "勾选要清理的项目，确认后删除")
        ) {
            GuidedStepHeader(currentStep: isScanning ? 1 : 2)

            if isScanning {
                Button {
                    viewModel.cancelScanAndReturnHome()
                } label: {
                    Text("停止扫描")
                        .font(.app(.body, weight: .medium))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                }
                .buttonStyle(AppleSecondaryButtonStyle())
                .padding(.leading, 6)
            }
        }
    }

    // MARK: - Smart Summary Header

    private var summaryHeaderCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 16) {
                LivelyScanRadarOrb(
                    isScanning: isScanning,
                    isClean: viewModel.totalFoundBytes == 0
                )

                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(isScanning ? String(localized: "正在智能扫描你的 Mac") : (viewModel.totalFoundBytes > 0 ? String(localized: "发现可释放空间") : String(localized: "你的 Mac 非常干净")))
                            .font(.app(.headline, weight: .semibold, design: .rounded))
                            .foregroundColor(.primary)

                        Text(ByteFormatter.formatBytes(viewModel.totalFoundBytes))
                            .font(.app(.title, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .contentTransition(.numericText())
                            .animation(.spring(response: 0.35, dampingFraction: 0.85), value: viewModel.totalFoundBytes)
                            .foregroundStyle(viewModel.totalFoundBytes > 0 ? ApplePalette.primaryGradient : ApplePalette.mintGradient)

                        if let scoped = viewModel.activeScanCategory {
                            ApplePillBadge(text: String(localized: "专项 · \(scoped.displayName)"), tint: .blue)
                        }
                    }

                    if isScanning {
                        HStack(spacing: 8) {
                            Text("已完成 \(viewModel.completedRulesCount) / \(max(viewModel.totalRulesCount, 1)) 项规则")
                                .font(.app(.caption, weight: .medium))
                                .monospacedDigit()
                                .foregroundColor(.secondary)
                            Text("·")
                                .foregroundColor(.secondary.opacity(0.6))
                            Text(viewModel.currentScanPath)
                                .font(.app(.caption))
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    } else {
                        Text("已为你自动勾选安全可清理的「建议清理」项；标记「谨慎清理」的项目默认不勾选。点右侧箭头可以查看每项的明细。")
                            .font(.app(.body))
                            .foregroundColor(.secondary)
                            .lineLimit(2)
                    }
                }

                Spacer(minLength: 12)

                // Smart selection preset controls (shown once results arrive)
                if !isScanning && viewModel.cleanableCount > 0 {
                    HStack(spacing: 6) {
                        // Selection is frozen while a clean works through it.
                        presetButton(title: String(localized: "智能推荐"), icon: "wand.and.stars", action: { viewModel.selectRecommended() })
                        presetButton(title: String(localized: "全选"), icon: "checkmark.circle", action: { viewModel.selectAllCleanable() })
                        presetButton(title: String(localized: "取消选择"), icon: "circle", action: { viewModel.deselectAll() })
                    }
                    .disabled(viewModel.isCleaning)
                }
            }

            if isScanning {
                ProgressView(value: viewModel.progressFraction)
                    .tint(.accentColor)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
        .background(.ultraThinMaterial)
    }

    private func presetButton(title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.app(.caption2))
                Text(title)
                    .font(.app(.caption, weight: .medium))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
        }
        .buttonStyle(AppleSecondaryButtonStyle())
    }

    // MARK: - Grouped Category List

    private var resultsListArea: some View {
        ScrollView(.vertical, showsIndicators: true) {
            LazyVStack(alignment: .leading, spacing: 14) {
                ForEach(JunkCategory.allCases, id: \.self) { category in
                    let items = viewModel.results.filter { $0.rule.category == category }
                    if !items.isEmpty || isScanning {
                        categoryCard(category: category, items: items)
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 18)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func categoryCard(category: JunkCategory, items: [RuleScanResult]) -> some View {
        let catTotal = items.reduce(0) { $0 + $1.totalBytes }
        let catSelected = items.filter(\.isSelected).reduce(0) { $0 &+ viewModel.bytesToRemove(for: $1) }
        let cleanableItems = items.filter { $0.totalBytes > 0 }
        let allCategorySelected = !cleanableItems.isEmpty && cleanableItems.allSatisfy(\.isSelected)
        let isCollapsed = collapsedCategories.contains(category)

        return VStack(spacing: 0) {
            // Category Header
            HStack(spacing: 12) {
                AppleSquircleIcon(
                    systemName: iconForCategory(category),
                    gradient: gradientForCategory(category),
                    size: 30,
                    iconSize: 13
                )

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(category.displayName)
                            .font(.app(.callout, weight: .semibold))
                            .foregroundColor(.primary)

                        Text(subtitleForCategory(category))
                            .font(.app(.caption))
                            .foregroundColor(.secondary)
                    }

                    Text(
                        items.isEmpty
                            ? "等待检测..."
                            : "共发现 \(ByteFormatter.formatBytes(catTotal)) · 已选 \(ByteFormatter.formatBytes(catSelected))"
                    )
                    .font(.app(.caption))
                    .monospacedDigit()
                    .foregroundColor(.secondary)
                }

                Spacer()

                if !cleanableItems.isEmpty && !isScanning {
                    Button(allCategorySelected ? "取消本类" : "全选本类") {
                        viewModel.toggleCategorySelection(category)
                    }
                    .font(.app(.caption, weight: .medium))
                    .foregroundColor(.accentColor)
                    .buttonStyle(.plain)
                    .padding(.trailing, 6)
                    .disabled(viewModel.isCleaning)
                }

                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        if isCollapsed {
                            collapsedCategories.remove(category)
                        } else {
                            collapsedCategories.insert(category)
                        }
                    }
                } label: {
                    Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                        .font(.app(.caption, weight: .semibold))
                        .foregroundColor(.secondary)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)

            if !isCollapsed && !items.isEmpty {
                Divider().opacity(0.5).padding(.horizontal, 14)

                // After the scan, rules that found nothing fold into one line so the ones that
                // matter are not scattered among them.
                let foldClean = !isScanning && !shownCleanCategories.contains(category)
                let cleanItems = items.filter { $0.totalBytes == 0 }
                let rows = foldClean ? items.filter { $0.totalBytes > 0 } : items

                VStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, item in
                        ruleRow(item)
                        if index < rows.count - 1 {
                            Divider().opacity(0.35).padding(.leading, 44).padding(.trailing, 14)
                        }
                    }

                    if !isScanning && !cleanItems.isEmpty {
                        if !rows.isEmpty {
                            Divider().opacity(0.35).padding(.leading, 44).padding(.trailing, 14)
                        }
                        Button {
                            withAnimation(.easeInOut(duration: 0.16)) {
                                if foldClean {
                                    shownCleanCategories.insert(category)
                                } else {
                                    shownCleanCategories.remove(category)
                                }
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "checkmark.circle")
                                    .font(.app(.caption))
                                    .foregroundColor(.green.opacity(0.85))
                                Text(foldClean ? "另有 \(cleanItems.count) 项很干净，点击查看" : "收起很干净的 \(cleanItems.count) 项")
                                    .font(.app(.caption))
                                    .foregroundColor(.secondary)
                                Spacer()
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.72))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.8)
        )
    }

    private func ruleRow(_ item: RuleScanResult) -> some View {
        let isExpanded = expandedRuleIDs.contains(item.id)
        let isHovered = hoveredRuleID == item.id
        let hasDetails = !item.topEntries.isEmpty

        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                // Named after the rule for VoiceOver; the row draws the name next to it.
                Toggle(item.rule.displayName, isOn: Binding(
                    get: { item.isSelected },
                    set: { _ in viewModel.toggleRuleSelection(id: item.id) }
                ))
                .labelsHidden()
                .toggleStyle(.checkbox)
                .disabled(item.totalBytes == 0 || isScanning || viewModel.isCleaning)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 7) {
                        Text(item.rule.displayName)
                            .font(.app(.callout, weight: .medium))
                            .foregroundColor(item.totalBytes == 0 ? .secondary : .primary)

                        if item.totalBytes > 0 {
                            ApplePillBadge(
                                text: item.rule.riskLevel.badgeText,
                                tint: item.rule.riskLevel == .cautious ? .orange : .green
                            )
                        }

                        if item.fileCount > 0 {
                            Text("\(item.fileCount) 项")
                                .font(.app(.caption2))
                                .foregroundColor(.secondary.opacity(0.85))
                        }
                        let keptCount = viewModel.excludedCount(forRule: item.id)
                        if keptCount > 0 {
                            ApplePillBadge(text: String(localized: "已保留 \(keptCount) 项"), tint: .blue)
                        }
                    }

                    Text(item.rule.displayDescription)
                        .font(.app(.caption))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 10)

                if item.totalBytes == 0 {
                    Text("很干净")
                        .font(.app(.caption, weight: .medium))
                        .foregroundColor(.green.opacity(0.85))
                } else {
                    Text(ByteFormatter.formatBytes(viewModel.bytesToRemove(for: item)))
                        .font(.app(.callout, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundColor(item.isSelected ? .primary : .secondary)
                        .frame(minWidth: 72, alignment: .trailing)
                }

                if hasDetails {
                    Button {
                        toggleExpanded(item.id)
                    } label: {
                        Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                            .font(.app(.caption2, weight: .semibold))
                            .foregroundColor(.secondary.opacity(0.8))
                            .frame(width: 22, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(isExpanded ? "收起" : "查看占用最多的几项")
                    .accessibilityLabel(isExpanded ? "收起明细" : "展开明细")
                } else {
                    Color.clear.frame(width: 22)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(isHovered ? Color.primary.opacity(0.035) : Color.clear)
            .contentShape(Rectangle())
            .onHover { hovering in
                hoveredRuleID = hovering ? item.id : (hoveredRuleID == item.id ? nil : hoveredRuleID)
            }
            // Clicking a row selects it, as in the other tools; the chevron opens the details.
            .onTapGesture {
                guard item.totalBytes > 0, !isScanning, !viewModel.isCleaning else { return }
                viewModel.toggleRuleSelection(id: item.id)
            }

            // Expandable top matched files preview
            if isExpanded && hasDetails {
                VStack(alignment: .leading, spacing: 5) {
                    Text("占用最多的几项：")
                        .font(.app(.caption2, weight: .medium))
                        .foregroundColor(.secondary)
                        .padding(.bottom, 2)

                    ForEach(Array(item.topEntries.prefix(5).enumerated()), id: \.offset) { _, entry in
                        HStack(spacing: 8) {
                            Image(systemName: entry.isDirectory ? "folder.fill" : "doc.fill")
                                .font(.app(.caption2))
                                .foregroundColor(.secondary)
                            Text(URL(fileURLWithPath: entry.path).lastPathComponent)
                                .font(.app(.caption))
                                .foregroundColor(.primary.opacity(0.9))
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .help(entry.path)
                            Spacer()
                            Text(ByteFormatter.formatBytes(entry.sizeBytes))
                                .font(.app(.caption, design: .monospaced))
                                .foregroundColor(.secondary)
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
                        .onHover { hovering in
                            if hovering {
                                QuickLookCoordinator.shared.activePreviewPath = entry.path
                            } else if QuickLookCoordinator.shared.activePreviewPath == entry.path {
                                QuickLookCoordinator.shared.activePreviewPath = nil
                            }
                        }
                        .fileContextMenu(path: entry.path)
                    }

                    Button {
                        itemsSheetResult = item
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "list.bullet")
                                .font(.app(.caption2))
                            Text("查看完整清单，选择要保留的项目…")
                                .font(.app(.caption, weight: .medium))
                        }
                    }
                    .buttonStyle(.plain)
                    .foregroundColor(.accentColor)
                    .padding(.top, 3)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .padding(.leading, 28)
                .background(Color.primary.opacity(0.03))
            }
        }
    }

    // MARK: - Sticky Bottom Action Bar

    private var stickyBottomBar: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                if viewModel.isCleaning {
                    cleaningProgress
                } else if isScanning {
                    Text("正在安全分析目录，不会修改任何文件...")
                        .font(.app(.body, weight: .medium))
                        .foregroundColor(.secondary)
                } else if viewModel.selectedBytes > 0 {
                    HStack(spacing: 6) {
                        Text("已选 \(viewModel.selectedCount) 项 · 预计释放")
                            .font(.app(.body))
                            .foregroundColor(.secondary)
                        Text(ByteFormatter.formatBytes(viewModel.selectedBytes))
                            .font(.app(.callout, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundColor(.primary)

                        if viewModel.cautiousSelectedCount > 0 {
                            ApplePillBadge(text: String(localized: "含 \(viewModel.cautiousSelectedCount) 项谨慎清理"), tint: .orange)
                        }
                    }
                } else {
                    Text(viewModel.totalFoundBytes > 0 ? "请勾选需要清理的条目，或点击上方「智能推荐」" : "未发现需要清理的冗余缓存")
                        .font(.app(.body))
                        .foregroundColor(.secondary)
                }
            }

            Spacer()

            if viewModel.isCleaning {
                Button {
                    viewModel.cancelClean()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "stop.fill")
                            .font(.app(.caption2))
                        Text("停止清理")
                            .font(.app(.body, weight: .medium))
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                }
                .buttonStyle(AppleSecondaryButtonStyle())
                .disabled(viewModel.cleanProgress?.phase == .removingSystemItems)
                .help(viewModel.cleanProgress?.phase == .removingSystemItems
                    ? "系统级项目正在由特权助手一次性删除，无法中途停止"
                    : "在下一项之前停止；已经删除的文件无法恢复")
            } else if !isScanning {
                Button {
                    viewModel.startScan(category: viewModel.activeScanCategory)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.clockwise")
                            .font(.app(.caption))
                        Text("重新扫描")
                            .font(.app(.body, weight: .medium))
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                }
                .buttonStyle(AppleSecondaryButtonStyle())
                .disabled(viewModel.isCleaning)

                Button {
                    showCleanConfirm = true
                } label: {
                    HStack(spacing: 6) {
                        if viewModel.isCleaning {
                            ProgressView()
                                .controlSize(.small)
                                .tint(.white)
                        } else {
                            Image(systemName: "sparkles")
                                .font(.app(.body, weight: .semibold))
                        }
                        Text(viewModel.isCleaning ? "正在清理..." : "清理所选项")
                            .font(.app(.callout, weight: .semibold))
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 9)
                }
                .buttonStyle(
                    ApplePrimaryButtonStyle(
                        gradient: ApplePalette.mintGradient,
                        isDisabled: viewModel.selectedBytes == 0 || viewModel.isCleaning
                    )
                )
                .disabled(viewModel.selectedBytes == 0 || viewModel.isCleaning)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
        .background(.ultraThinMaterial)
    }

    /// Progress bar and status line shown in the bottom bar while a clean runs.
    private var cleaningProgress: some View {
        let progress = viewModel.cleanProgress
        let status: String
        switch progress?.phase {
        case .removing?:
            status = String(localized: "正在删除 \(progress?.completed ?? 0) / \(progress?.total ?? 0) 项 · 已释放 \(ByteFormatter.formatBytes(progress?.freedBytes ?? 0))")
        case .removingSystemItems?:
            status = String(localized: "正在由特权助手删除系统级项目…")
        case .preparing?, nil:
            status = String(localized: "正在列出要删除的项目…")
        }
        return VStack(alignment: .leading, spacing: 5) {
            Text(status)
                .font(.app(.body, weight: .medium))
                .monospacedDigit()
                .foregroundColor(.primary)
            if let fraction = progress?.fraction {
                ProgressView(value: fraction)
                    .frame(maxWidth: 360)
            } else {
                ProgressView()
                    .progressViewStyle(.linear)
                    .frame(maxWidth: 360)
            }
            if let current = progress?.currentItem, !current.isEmpty, progress?.phase == .removing {
                Text(current)
                    .font(.app(.caption2))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: 360, alignment: .leading)
            }
        }
    }

    private func toggleExpanded(_ id: String) {
        withAnimation(.easeInOut(duration: 0.16)) {
            if expandedRuleIDs.contains(id) {
                expandedRuleIDs.remove(id)
            } else {
                expandedRuleIDs.insert(id)
            }
        }
    }

    // MARK: - Helpers

    private var cleanConfirmTitle: String {
        viewModel.cautiousSelectedCount > 0
            ? String(localized: "确认清理所选项目？其中 \(viewModel.cautiousSelectedCount) 项为「谨慎清理」")
            : String(localized: "确认清理所选项目？")
    }

    /// Smart Scan removes caches and logs directly instead of moving them to the Trash, so the
    /// confirmation has to say so plainly before anything is deleted.
    private var cleanConfirmMessage: String {
        var lines = [
            String(localized: "将删除 \(viewModel.selectedCount) 项缓存与日志，共 \(ByteFormatter.formatBytes(viewModel.selectedBytes))。"),
            String(localized: "这些文件会被直接删除，不会进入废纸篓，删除后无法恢复。"),
        ]
        if viewModel.excludedTotalCount > 0 {
            lines.append(String(localized: "你选择保留的 \(viewModel.excludedTotalCount) 项不会删除。"))
        }
        if viewModel.cautiousSelectedCount > 0 {
            lines.append(String(localized: "「谨慎清理」项可能包含登录状态、离线数据或下载缓存，相关应用可能需要重新登录或重新下载。"))
        }
        return lines.joined(separator: "\n\n")
    }

    private var isScanning: Bool {
        if case .scanning = viewModel.screen { return true }
        return false
    }

    private func iconForCategory(_ cat: JunkCategory) -> String {
        switch cat {
        case .system: return "gearshape.fill"
        case .application: return "square.grid.2x2.fill"
        case .browser: return "safari.fill"
        }
    }

    private func subtitleForCategory(_ cat: JunkCategory) -> String {
        switch cat {
        case .system: return String(localized: "系统日志、崩溃报告与临时缓存")
        case .application: return String(localized: "常用桌面软件与开发工具缓存")
        case .browser: return String(localized: "浏览器网页缓存与临时媒体数据")
        }
    }

    private func gradientForCategory(_ cat: JunkCategory) -> LinearGradient {
        switch cat {
        case .system:
            return LinearGradient(colors: [.orange, Color(red: 0.92, green: 0.45, blue: 0.1)], startPoint: .topLeading, endPoint: .bottomTrailing)
        case .application:
            return ApplePalette.primaryGradient
        case .browser:
            return LinearGradient(colors: [.cyan, .blue], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }
}

// MARK: - Clean Complete View

struct CleanCompleteView: View {
    let summary: CleanSummary
    let onDone: () -> Void
    let onRescan: () -> Void
    let onOpenSettings: () -> Void

    @State private var appeared = false
    @State private var showFailedPaths = false

    private var freedNothing: Bool {
        summary.freedBytes == 0 && summary.removedCount == 0
    }

    private var hasIssues: Bool {
        summary.privilegedUnavailable || !summary.failedPaths.isEmpty
    }

    private var headline: String {
        if summary.wasCancelled {
            return freedNothing ? String(localized: "清理已停止，没有删除文件") : String(localized: "清理已停止")
        }
        if freedNothing {
            return hasIssues || summary.skippedCount > 0 ? String(localized: "没有删除任何文件") : String(localized: "没有需要删除的文件")
        }
        return hasIssues || summary.skippedCount > 0 ? String(localized: "已释放部分空间") : String(localized: "空间已释放")
    }

    private var footnote: String {
        if summary.wasCancelled {
            let rest = summary.notAttemptedCount > 0 ? String(localized: "剩下的 \(summary.notAttemptedCount) 项没有处理，") : ""
            return freedNothing
                ? String(localized: "\(rest)可以重新扫描后再清理。")
                : String(localized: "已经删除的文件无法恢复；\(rest)可以重新扫描后再清理。")
        }
        if freedNothing {
            if hasIssues {
                return String(localized: "所选项目都没能删除，原因见下方。")
            }
            return summary.skippedCount > 0
                ? String(localized: "所选项目位于受保护的位置，已按安全规则跳过。")
                : String(localized: "所选项目在清理前已经不存在了。")
        }
        return String(localized: "只删除了你勾选的缓存与日志，其他文件没有改动。")
    }

    var body: some View {
        VStack(spacing: 0) {
            ModuleHeaderView(title: String(localized: "智能扫描"), subtitle: summary.wasCancelled ? String(localized: "清理已停止") : String(localized: "清理结果")) {
                GuidedStepHeader(currentStep: 3)
            }

            Divider().opacity(0.6)

            // Scrolls only when the issue cards and failure list do not fit; otherwise centered.
            GeometryReader { geo in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 20) {
                        ZStack {
                            if !freedNothing {
                                AmbientMacAura(primary: .green, secondary: .mint, size: 136)
                            }
                            Circle()
                                .stroke((freedNothing ? Color.orange : Color.green).opacity(appeared ? 0.18 : 0.0), lineWidth: 1.5)
                                .frame(width: appeared ? 114 : 76, height: appeared ? 114 : 76)
                            Circle()
                                .fill((freedNothing ? Color.orange : Color.green).opacity(0.14))
                                .frame(width: 92, height: 92)
                            Image(systemName: freedNothing ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                                .font(.system(size: 54))
                                .foregroundStyle(freedNothing ? LinearGradient(colors: [.orange, .orange], startPoint: .top, endPoint: .bottom) : ApplePalette.mintGradient)
                                .scaleEffect(appeared ? 1.0 : 0.6)
                        }
                        .animation(.spring(response: 0.55, dampingFraction: 0.72), value: appeared)
                        .onAppear { appeared = true }

                        VStack(spacing: 6) {
                            Text(headline)
                                .font(.app(.headline, weight: .medium))
                                .foregroundColor(.secondary)

                            if !freedNothing {
                                Text(ByteFormatter.formatBytes(summary.freedBytes))
                                    .font(.system(size: 38, weight: .bold, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundStyle(ApplePalette.mintGradient)
                            }

                            Text(footnote)
                                .font(.app(.body))
                                .foregroundColor(.secondary)
                                .padding(.top, 2)
                        }

                        // 3 balanced summary stat cards
                        HStack(spacing: 12) {
                            summaryStatCard(title: String(localized: "释放空间"), value: ByteFormatter.formatBytes(summary.freedBytes), tint: .green)
                            summaryStatCard(title: String(localized: "已删除"), value: String(localized: "\(summary.removedCount) 项"), tint: .blue)
                            summaryStatCard(title: String(localized: "未删除"), value: String(localized: "\(summary.skippedCount) 项"), tint: summary.skippedCount > 0 ? .orange : .secondary)
                        }
                        .frame(maxWidth: 480)
                        .padding(.top, 4)

                        if summary.privilegedUnavailable {
                            issueCard(
                                icon: "lock.shield.fill",
                                title: String(localized: "系统级项目未清理"),
                                detail: String(localized: "清理系统缓存与诊断日志需要特权助手。在「设置与权限」里安装并允许后再试。"),
                                actionTitle: String(localized: "打开设置"),
                                action: onOpenSettings
                            )
                        }

                        if !summary.failedPaths.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                issueCard(
                                    icon: "doc.badge.ellipsis",
                                    title: String(localized: "\(summary.failedPaths.count) 个文件没能删除"),
                                    detail: String(localized: "这些文件可能正被应用使用，或需要「完全磁盘访问权限」。可以关闭相关应用后重新扫描。"),
                                    actionTitle: showFailedPaths ? String(localized: "收起明细") : String(localized: "查看明细"),
                                    action: { withAnimation(.easeInOut(duration: 0.16)) { showFailedPaths.toggle() } }
                                )

                                if showFailedPaths {
                                    failedPathList
                                }
                            }
                            .frame(maxWidth: 520)
                        }

                        HStack(spacing: 12) {
                            Button {
                                onRescan()
                            } label: {
                                Text("重新扫描")
                                    .font(.app(.callout, weight: .medium))
                                    .frame(width: 120, height: 38)
                            }
                            .buttonStyle(AppleSecondaryButtonStyle())

                            Button {
                                onDone()
                            } label: {
                                Text("完成并返回")
                                    .font(.app(.callout, weight: .semibold))
                                    .frame(width: 150, height: 38)
                            }
                            .buttonStyle(ApplePrimaryButtonStyle())
                            .keyboardShortcut(.return, modifiers: [])
                        }
                        .padding(.top, 8)
                    }
                    .padding(.horizontal, 32)
                    .padding(.vertical, 24)
                    .frame(maxWidth: .infinity, minHeight: geo.size.height)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var failedPathList: some View {
        let shown = Array(summary.failedPaths.prefix(50))
        return ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(shown, id: \.self) { path in
                    HStack(spacing: 6) {
                        Text(path)
                            .font(.app(.caption, design: .monospaced))
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(path)
                        Spacer(minLength: 4)
                        Button {
                            let url = URL(fileURLWithPath: path)
                            if FileManager.default.fileExists(atPath: path) {
                                NSWorkspace.shared.activateFileViewerSelecting([url])
                            } else {
                                NSWorkspace.shared.open(url.deletingLastPathComponent())
                            }
                        } label: {
                            Image(systemName: "magnifyingglass")
                                .font(.app(.caption2))
                                .foregroundColor(.secondary)
                                .frame(width: 18, height: 18)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("在访达中显示")
                        .accessibilityLabel("在访达中显示")
                    }
                }
                if summary.failedPaths.count > shown.count {
                    Text("另有 \(summary.failedPaths.count - shown.count) 个文件未列出")
                        .font(.app(.caption))
                        .foregroundColor(.secondary)
                }
            }
            .padding(10)
        }
        .frame(maxHeight: 140)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(0.04))
        )
    }

    private func issueCard(
        icon: String,
        title: String,
        detail: String,
        actionTitle: String,
        action: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.app(.headline))
                .foregroundColor(.orange)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.app(.body, weight: .semibold))
                    .foregroundColor(.primary)
                Text(detail)
                    .font(.app(.caption))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer()

            Button(actionTitle, action: action)
                .font(.app(.caption, weight: .medium))
                .buttonStyle(AppleSecondaryButtonStyle(horizontalPadding: 12, verticalPadding: 6))
        }
        .padding(12)
        .frame(maxWidth: 520)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.orange.opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.orange.opacity(0.22), lineWidth: 0.8)
        )
    }

    private func summaryStatCard(title: String, value: String, tint: Color) -> some View {
        VStack(spacing: 4) {
            Text(value)
                .font(.app(.headline, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundColor(tint == .secondary ? .primary : tint)
            Text(title)
                .font(.app(.caption))
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.75))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.8)
        )
    }
}
