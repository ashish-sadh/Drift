import SwiftUI

/// The close/cancel control (tenet 15 — modern, native UI).
///
/// A text "Cancel"/"Close"/"Done" button reads as primitive (operator
/// 2026-12-01, 2026-12-04 "be modern about layouts"). In an iOS 26 toolbar
/// this is the system close role — the compact ✕ glass circle Apple's own
/// apps use for both "close" and "cancel this edit". Everywhere else (an
/// in-content sheet header, and Android, whose sheets draw their header as
/// content — #1089) it's a drawn ✕ in a soft circle, the same shape.
/// Older iOS in a toolbar keeps the word "Cancel".
///
/// Swipe-down sheets you only LOOK at shouldn't have this at all — see
/// tenet 15; this is for full-screen covers, edit sheets and headers that
/// can't rely on the swipe.
struct CloseButton: View {
    let action: () -> Void
    /// Drawn outside a toolbar (an in-content header row).
    let inContent: Bool

    init(inContent: Bool = false, action: @escaping () -> Void) {
        self.inContent = inContent
        self.action = action
    }

    var body: some View {
        #if os(Android)
        drawn
        #else
        if inContent {
            drawn
        } else if #available(iOS 26.0, *) {
            Button(role: .close, action: action)
                .accessibilityLabel("Close")
        } else {
            Button("Cancel", action: action)
        }
        #endif
    }

    var drawn: some View {
        Button(action: action) {
            Image(systemName: sym("xmark"))
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Theme.textSecondary)
                .frame(width: 30, height: 30)
                .background(Theme.cardBackgroundElevated, in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Close")
    }
}
