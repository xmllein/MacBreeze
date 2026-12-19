import SwiftUI

extension View {
    /// Closes a sheet with Esc. A SwiftUI sheet on macOS reacts to Esc only through a button
    /// bound to the cancel action, so this adds one that takes no space and that VoiceOver
    /// skips; the sheet's visible close button keeps Return.
    func closesOnEscape(_ action: @escaping @MainActor () -> Void) -> some View {
        background(
            Button("", action: action)
                .keyboardShortcut(.cancelAction)
                .opacity(0)
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
        )
    }
}
