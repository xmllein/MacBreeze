import AppKit
import CoreKit

/// The last batch a tool moved to the Trash, offered back on its success banner with
/// *撤销* and *在废纸篓中显示*.
struct TrashUndoOffer: Equatable {
    let items: [TrashedItem]
    /// The banner message this offer belongs to. When the banner shows another message, the
    /// buttons are hidden, so they never appear next to text about something else.
    let message: String

    /// An offer for `items`, or nil when macOS did not report where any of them went.
    static func make(items: [TrashedItem], message: String) -> TrashUndoOffer? {
        items.isEmpty ? nil : TrashUndoOffer(items: items, message: message)
    }

    /// Selects the batch in the Trash in Finder.
    func showInTrash() {
        let urls = items
            .filter { (try? FileManager.default.attributesOfItem(atPath: $0.trashedPath)) != nil }
            .map { URL(fileURLWithPath: $0.trashedPath) }
        if urls.isEmpty {
            let trash = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash")
            NSWorkspace.shared.open(trash)
        } else {
            NSWorkspace.shared.activateFileViewerSelecting(urls)
        }
    }

    /// The banner buttons for `offer`, when it belongs to the banner now showing `message`.
    static func bannerActions(
        for offer: TrashUndoOffer?,
        message: String,
        isRestoring: Bool,
        onUndo: @escaping () -> Void
    ) -> [BannerAction] {
        guard let offer, offer.message == message, !isRestoring else { return [] }
        return [
            BannerAction(title: String(localized: "在废纸篓中显示"), action: { offer.showInTrash() }),
            BannerAction(title: String(localized: "撤销"), action: onUndo),
        ]
    }

    /// What to tell the user after putting a batch back. `note` is added when everything was
    /// restored, for example to say the list shows the items again.
    static func restoreBanner(_ result: TrashRestorer.Result, note: String? = nil) -> (message: String, kind: StatusBannerKind) {
        let restored = result.restoredPaths.count
        let failed = result.failedPaths.count
        if failed == 0 {
            var text = String(localized: "已将 \(restored) 项放回原来的位置")
            if let note { text += String(localized: "，\(note)") }
            return (text, .success)
        }
        if restored == 0 {
            return (String(localized: "没能放回：这些项目可能已不在废纸篓里，或原来的位置已有同名文件。可以在废纸篓里手动选择「放回原处」。"), .warning)
        }
        return (String(localized: "已放回 \(restored) 项，另有 \(failed) 项没能放回（可能已不在废纸篓里，或原来的位置已有同名文件），可以在废纸篓里手动还原。"), .warning)
    }
}
