import SwiftUI

/// The top-bar close/cancel control (tenet 15 — modern, native UI).
///
/// iOS 26 draws a text toolbar button as a big glass capsule ("Cancel" in a
/// pill) — the operator called it "so primitive" (2026-12-01). Its native
/// replacement is the system close role: a compact ✕ glass circle, what
/// Apple's own iOS 26 apps use for both "close" and "cancel this edit".
/// Older iOS keeps the word "Cancel" (no capsule there); Android keeps its
/// own text button (Material top bar, no glass).
///
/// Swipe-down sheets you only LOOK at shouldn't have this at all — see
/// tenet 15; this is for full-screen covers and edit sheets.
struct CloseButton: View {
    let action: () -> Void

    init(action: @escaping () -> Void) { self.action = action }

    var body: some View {
        #if os(Android)
        Button("Cancel", action: action)
        #else
        if #available(iOS 26.0, *) {
            Button(role: .close, action: action)
                .accessibilityLabel("Cancel")
        } else {
            Button("Cancel", action: action)
        }
        #endif
    }
}
