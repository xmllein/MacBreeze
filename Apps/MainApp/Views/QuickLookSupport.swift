import AppKit
import QuickLookUI
import SwiftUI

/// Bridges macOS native Quick Look (`QLPreviewPanel`) into SwiftUI file lists so users can
/// press Space or choose "快速预览" from any file row's context menu.
@MainActor
final class QuickLookCoordinator: NSObject, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    static let shared = QuickLookCoordinator()

    /// Tracks the currently hovered file path for Spacebar quick preview. A row highlighted
    /// with the arrow keys takes precedence (see `ListKeyboardNavigator`).
    var activePreviewPath: String?

    private var previewURLs: [URL] = []
    private var selectedIndex: Int = 0

    func preview(path: String) {
        preview(paths: [path], selectedIndex: 0)
    }

    func preview(paths: [String], selectedIndex: Int = 0) {
        let validURLs = paths
            .filter { FileManager.default.fileExists(atPath: $0) }
            .map { URL(fileURLWithPath: $0) }
        guard !validURLs.isEmpty else { return }

        let clampedIndex = min(max(0, selectedIndex), validURLs.count - 1)
        let targetURL = validURLs[clampedIndex]

        guard let panel = QLPreviewPanel.shared() else { return }

        // If the exact same file is already open in Quick Look, toggle it closed like Finder.
        if panel.isVisible,
           previewURLs.indices.contains(panel.currentPreviewItemIndex),
           previewURLs[panel.currentPreviewItemIndex] == targetURL
        {
            panel.orderOut(nil)
            return
        }

        previewURLs = validURLs
        self.selectedIndex = clampedIndex
        panel.dataSource = self
        panel.delegate = self
        panel.reloadData()
        panel.currentPreviewItemIndex = clampedIndex
        panel.makeKeyAndOrderFront(nil)
    }

    @discardableResult
    func toggleActivePreview() -> Bool {
        if let panel = QLPreviewPanel.shared(), panel.isVisible {
            panel.orderOut(nil)
            return true
        }
        let target = ListKeyboardNavigator.shared.highlightedPath ?? activePreviewPath
        guard let path = target, FileManager.default.fileExists(atPath: path) else {
            return false
        }
        preview(path: path)
        return true
    }

    /// While the preview panel is open, shows `path` in it instead, as Finder does when the
    /// selection moves.
    func followIfVisible(path: String) {
        guard let panel = QLPreviewPanel.shared(), panel.isVisible else { return }
        guard FileManager.default.fileExists(atPath: path) else { return }
        preview(path: path)
    }

    func closeIfVisible() -> Bool {
        if let panel = QLPreviewPanel.shared(), panel.isVisible {
            panel.orderOut(nil)
            return true
        }
        return false
    }

    func attach(to panel: QLPreviewPanel) {
        panel.dataSource = self
        panel.delegate = self
        panel.reloadData()
        if previewURLs.indices.contains(selectedIndex) {
            panel.currentPreviewItemIndex = selectedIndex
        }
    }

    func detach(from panel: QLPreviewPanel) {
        panel.dataSource = nil
        panel.delegate = nil
    }

    // MARK: - QLPreviewPanelDataSource

    nonisolated func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        MainActor.assumeIsolated {
            previewURLs.count
        }
    }

    nonisolated func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        let url: URL? = MainActor.assumeIsolated {
            guard previewURLs.indices.contains(index) else { return nil }
            return previewURLs[index]
        }
        return url as NSURL?
    }
}

/// Reusable macOS Finder-style right-click context menu for file/folder rows.
struct FileContextMenuModifier: ViewModifier {
    let path: String
    let canTrash: Bool
    let onTrash: (() -> Void)?

    func body(content: Content) -> some View {
        content.contextMenu {
            Button {
                QuickLookCoordinator.shared.preview(path: path)
            } label: {
                Label("快速预览 (空格)", systemImage: "eye")
            }

            Button {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
            } label: {
                Label("在访达中显示", systemImage: "folder")
            }

            Button {
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.setString(path, forType: .string)
            } label: {
                Label("拷贝路径", systemImage: "doc.on.doc")
            }

            if canTrash, let onTrash {
                Divider()
                Button(role: .destructive) {
                    onTrash()
                } label: {
                    Label("移至废纸篓", systemImage: "trash")
                }
            }
        }
    }
}

extension View {
    func fileContextMenu(
        path: String,
        canTrash: Bool = false,
        onTrash: (() -> Void)? = nil
    ) -> some View {
        modifier(FileContextMenuModifier(path: path, canTrash: canTrash, onTrash: onTrash))
    }
}

// MARK: - Sidebar Environment Keys

private struct SidebarVisibleEnvironmentKey: EnvironmentKey {
    static let defaultValue: Bool = false
}

private struct ToggleSidebarEnvironmentKey: EnvironmentKey {
    static let defaultValue: (@MainActor @Sendable () -> Void)? = nil
}

private struct GoBackEnvironmentKey: EnvironmentKey {
    static let defaultValue: (@MainActor @Sendable () -> Void)? = nil
}

extension EnvironmentValues {
    var isSidebarVisible: Bool {
        get { self[SidebarVisibleEnvironmentKey.self] }
        set { self[SidebarVisibleEnvironmentKey.self] = newValue }
    }

    var toggleSidebarAction: (@MainActor @Sendable () -> Void)? {
        get { self[ToggleSidebarEnvironmentKey.self] }
        set { self[ToggleSidebarEnvironmentKey.self] = newValue }
    }

    /// Returns to the previous page; nil when there is none.
    var goBackAction: (@MainActor @Sendable () -> Void)? {
        get { self[GoBackEnvironmentKey.self] }
        set { self[GoBackEnvironmentKey.self] = newValue }
    }
}
