import AppKit
import SwiftUI

/// Keyboard control for the result list on the current page, so lists work without a mouse:
/// ↑ and ↓ move a highlight, Space previews the highlighted file, Return checks or unchecks
/// it (or opens it, depending on the list) and Esc clears the highlight.
///
/// One list is active at a time: the page that appeared last registers its list, and leaving
/// the page removes it. Keys arrive from the main app's key monitor (`handleKeyDown`).
@MainActor
final class ListKeyboardNavigator: ObservableObject {
    static let shared = ListKeyboardNavigator()

    /// The highlighted row: a file path from the active list.
    @Published private(set) var highlightedPath: String?

    struct Actions {
        /// Return (and Enter). For lists with checkboxes it checks or unchecks the row.
        var onReturn: ((String) -> Void)?
        /// → , for lists that open a row, such as a folder in Space Analyzer.
        var onRight: ((String) -> Void)?
        /// ← , for lists that can go back up, such as Space Analyzer.
        var onLeft: (() -> Void)?
        /// ← and → move the highlight too, for rows of tiles such as photos.
        var leftRightMove = false
    }

    private struct Registration {
        let listID: String
        var rowPaths: [String]
        var actions: Actions
    }

    private var registration: Registration?

    func register(listID: String, rowPaths: [String], actions: Actions) {
        if registration?.listID != listID {
            highlightedPath = nil
        }
        registration = Registration(listID: listID, rowPaths: rowPaths, actions: actions)
        dropHighlightIfGone()
    }

    func update(listID: String, rowPaths: [String], actions: Actions) {
        guard registration?.listID == listID else { return }
        registration?.rowPaths = rowPaths
        registration?.actions = actions
        dropHighlightIfGone()
    }

    func unregister(listID: String) {
        guard registration?.listID == listID else { return }
        registration = nil
        highlightedPath = nil
    }

    /// Moves the highlight to a row the user clicked, so the keys continue from there.
    func highlight(_ path: String) {
        guard registration?.rowPaths.contains(path) == true else { return }
        highlightedPath = path
    }

    func clearHighlight() {
        highlightedPath = nil
    }

    /// Handles a key press without modifiers. Returns true when the key was used.
    func handleKeyDown(keyCode: UInt16) -> Bool {
        guard let registration, !registration.rowPaths.isEmpty else { return false }
        switch keyCode {
        case KeyCode.down:
            move(by: 1, in: registration.rowPaths)
            return true
        case KeyCode.up:
            move(by: -1, in: registration.rowPaths)
            return true
        case KeyCode.returnKey, KeyCode.keypadEnter:
            guard let path = highlightedPath, let onReturn = registration.actions.onReturn else { return false }
            onReturn(path)
            return true
        case KeyCode.right:
            if registration.actions.leftRightMove {
                move(by: 1, in: registration.rowPaths)
                return true
            }
            guard let path = highlightedPath, let onRight = registration.actions.onRight else { return false }
            onRight(path)
            return true
        case KeyCode.left:
            if registration.actions.leftRightMove {
                move(by: -1, in: registration.rowPaths)
                return true
            }
            guard let onLeft = registration.actions.onLeft else { return false }
            onLeft()
            return true
        case KeyCode.escape:
            guard highlightedPath != nil else { return false }
            highlightedPath = nil
            return true
        default:
            return false
        }
    }

    private func move(by step: Int, in rows: [String]) {
        let start: Int
        if let current = highlightedPath, let index = rows.firstIndex(of: current) {
            start = index + step
        } else if let hovered = QuickLookCoordinator.shared.activePreviewPath,
                  let index = rows.firstIndex(of: hovered)
        {
            // Start from the row under the pointer.
            start = index
        } else {
            start = step > 0 ? 0 : rows.count - 1
        }
        let path = rows[min(max(0, start), rows.count - 1)]
        highlightedPath = path
        QuickLookCoordinator.shared.followIfVisible(path: path)
    }

    private func dropHighlightIfGone() {
        if let path = highlightedPath, registration?.rowPaths.contains(path) != true {
            highlightedPath = nil
        }
    }

    enum KeyCode {
        static let returnKey: UInt16 = 36
        static let space: UInt16 = 49
        static let escape: UInt16 = 53
        static let keypadEnter: UInt16 = 76
        static let left: UInt16 = 123
        static let right: UInt16 = 124
        static let down: UInt16 = 125
        static let up: UInt16 = 126
    }
}

private struct KeyboardNavigableListModifier: ViewModifier {
    let listID: String
    let rowPaths: [String]
    let actions: ListKeyboardNavigator.Actions

    func body(content: Content) -> some View {
        content
            .onAppear {
                ListKeyboardNavigator.shared.register(listID: listID, rowPaths: rowPaths, actions: actions)
            }
            .onDisappear {
                ListKeyboardNavigator.shared.unregister(listID: listID)
            }
            .onChange(of: rowPaths) { paths in
                ListKeyboardNavigator.shared.update(listID: listID, rowPaths: paths, actions: actions)
            }
    }
}

private struct KeyboardHighlightModifier: ViewModifier {
    let isHighlighted: Bool
    var cornerRadius: CGFloat = 8

    func body(content: Content) -> some View {
        content.overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(Color.accentColor, lineWidth: 2)
                .opacity(isHighlighted ? 1 : 0)
                .allowsHitTesting(false)
        )
    }
}

extension View {
    /// Makes this list the one the arrow keys move through. `rowPaths` are the rows' file
    /// paths in display order; each row also needs `.id(path)` so the list can scroll to it.
    func keyboardNavigableList(
        id listID: String,
        rowPaths: [String],
        onReturn: ((String) -> Void)? = nil,
        onRight: ((String) -> Void)? = nil,
        onLeft: (() -> Void)? = nil,
        leftRightMove: Bool = false
    ) -> some View {
        modifier(KeyboardNavigableListModifier(
            listID: listID,
            rowPaths: rowPaths,
            actions: ListKeyboardNavigator.Actions(
                onReturn: onReturn,
                onRight: onRight,
                onLeft: onLeft,
                leftRightMove: leftRightMove
            )
        ))
    }

    /// The ring drawn around the row the arrow keys have reached.
    func keyboardHighlight(_ isHighlighted: Bool, cornerRadius: CGFloat = 8) -> some View {
        modifier(KeyboardHighlightModifier(isHighlighted: isHighlighted, cornerRadius: cornerRadius))
    }

    /// Scrolls `proxy` so the highlighted row stays in view.
    func scrollsToKeyboardHighlight(_ proxy: ScrollViewProxy, highlightedPath: String?) -> some View {
        onChange(of: highlightedPath) { path in
            guard let path else { return }
            proxy.scrollTo(path)
        }
    }
}
