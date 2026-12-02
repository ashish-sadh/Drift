import SwiftUI
import DriftCore

/// Today's supplements as one row of tap-to-check chips (operator 2026-12-02:
/// "just a check mark kind thing in dashboard but don't take too much real
/// estate"). Only what's due today; a tap marks it taken, a second tap undoes.
/// The count on the right opens the full Supplements screen. Renders nothing
/// when nothing is due, so it never costs space on an off day.
///
/// Replaces both the old "Supplements 0/3 taken" row and the "Supplements
/// missed — Ask AI" nudge: an always-visible checklist IS the reminder.
struct SupplementCheckStrip: View {
    @Bindable var viewModel: SupplementViewModel
    let onOpen: () -> Void

    var body: some View {
        let due = viewModel.dueToday
        if !due.isEmpty {
            HStack(spacing: 10) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(due) { s in
                            SupplementChip(name: s.name, taken: viewModel.isTaken(s.id ?? 0)) {
                                if let id = s.id { viewModel.toggleTaken(supplementId: id) }
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
                // A horizontal ScrollView collapses to nothing on SkipUI without
                // a floor (skipui_sheet_chrome_and_hscroll_height_traps).
                .frame(minHeight: 36)

                Button(action: onOpen) {
                    HStack(spacing: 2) {
                        Text("\(viewModel.takenCount)/\(viewModel.totalCount)")
                            .font(.subheadline.weight(.bold).monospacedDigit())
                            .foregroundStyle(viewModel.takenCount == viewModel.totalCount ? Theme.deficit : Theme.textSecondary)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Theme.textTertiary)
                    }
                    .frame(minHeight: 36)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Supplements, \(viewModel.takenCount) of \(viewModel.totalCount) taken. Open"))
            }
            .padding(.leading, 12).padding(.trailing, 14).padding(.vertical, 8)
            .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: Theme.radiusControl))
            .overlay(RoundedRectangle(cornerRadius: Theme.radiusControl).strokeBorder(Theme.separator, lineWidth: 0.5))
        }
    }
}

/// One supplement as a capsule: ring + name, filling green with a check once taken.
struct SupplementChip: View {
    let name: String
    let taken: Bool
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 6) {
                ZStack {
                    if taken {
                        Image(systemName: sym("checkmark.circle.fill"))
                            .font(.system(size: 16))
                            .foregroundStyle(Theme.deficit)
                    } else {
                        // Material has no outline circle (Symbols.swift) — draw it.
                        Circle().stroke(Theme.textTertiary, lineWidth: 1.5)
                            .frame(width: 14, height: 14)
                    }
                }
                .frame(width: 16, height: 16)
                Text(name)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(taken ? Theme.textSecondary : Theme.textPrimary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(taken ? Theme.deficit.opacity(0.12) : Theme.cardBackgroundElevated, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(taken ? "\(name), taken" : "Mark \(name) taken"))
    }
}
