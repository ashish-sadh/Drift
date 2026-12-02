import SwiftUI
import DriftCore

/// Add supplements in as few taps as possible (operator 2026-12-02: "easy to
/// add new supplements, with a list of common ones"). One search field over
/// the common list: tap a row to add it (it ticks and STAYS — add three in a
/// row without reopening), or type anything and add it as-is. Amount and
/// schedule come from the preset; change them later from the row's edit.
struct AddSupplementView: View {
    @Bindable var viewModel: SupplementViewModel
    @Environment(\.dismiss) var dismiss
    @State var query = ""

    var matches: [SupplementPreset] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return SupplementPreset.common }
        return SupplementPreset.common.filter { $0.name.localizedCaseInsensitiveContains(q) }
    }

    /// The typed name, when it isn't already a preset or in the stack.
    var customName: String? {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty,
              !SupplementPreset.common.contains(where: { $0.name.caseInsensitiveCompare(q) == .orderedSame }),
              !viewModel.isAdded(q) else { return nil }
        return q
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: sym("magnifyingglass")).foregroundStyle(Theme.textTertiary)
                TextField("Search or type a name", text: $query)
                    .autocorrectionDisabled()
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .background(Theme.cardBackgroundElevated, in: RoundedRectangle(cornerRadius: 12))
            .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 4)
            List {
                if let name = customName {
                    Button {
                        viewModel.addCustomSupplement(name: name, dosage: nil, unit: nil)
                        query = ""
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: sym("plus.circle.fill"))
                                .font(.title3).foregroundStyle(Theme.accent)
                            Text("Add “\(name)”").font(.subheadline.weight(.semibold))
                            Spacer()
                            Text("Daily").font(.caption).foregroundStyle(Theme.textTertiary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                ForEach(matches) { preset in
                    presetRow(preset)
                }
            }
            .listStyle(.plain)
            }
            .navigationTitle("Add Supplements").navigationBarTitleDisplayMode(.inline)
        }
        .presentationDragIndicator(.visible)
    }

    func presetRow(_ preset: SupplementPreset) -> some View {
        let added = viewModel.isAdded(preset.name)
        return Button {
            viewModel.addPreset(preset)
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(preset.name).font(.subheadline.weight(.medium))
                        .foregroundStyle(Theme.textPrimary)
                    Text("\(preset.dosage) \(preset.unit) · \(preset.weekly ? "Weekly" : "Daily")")
                        .font(.caption).foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                Image(systemName: sym(added ? "checkmark.circle.fill" : "plus.circle"))
                    .font(.title3)
                    .foregroundStyle(added ? Theme.deficit : Theme.accent)
            }
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(added)
        .accessibilityLabel(Text(added ? "\(preset.name), added" : "Add \(preset.name)"))
    }
}

/// How often — Daily, Every other day, or chosen weekdays. Shared by the edit
/// sheet; a binding so the sheet saves it with everything else.
struct SupplementSchedulePicker: View {
    @Binding var schedule: SupplementSchedule

    enum Mode: String, CaseIterable, Hashable {
        case daily = "Daily", alternate = "Every other day", days = "Some days"
    }

    var mode: Mode {
        switch schedule {
        case .daily: return .daily
        case .everyNDays: return .alternate
        case .days: return .days
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("How often", selection: Binding(get: { mode }, set: { set($0) })) {
                ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            if case .days(let set) = schedule {
                HStack(spacing: 6) {
                    ForEach([2, 3, 4, 5, 6, 7, 1], id: \.self) { wd in
                        WeekdayToggle(letter: Self.letter(wd), on: set.contains(wd)) {
                            var next = set
                            if next.contains(wd) { next.remove(wd) } else { next.insert(wd) }
                            // Never leave it empty — an empty set would mean "never".
                            if !next.isEmpty { schedule = next.count == 7 ? .daily : .days(next) }
                        }
                    }
                }
            }
        }
    }

    func set(_ m: Mode) {
        switch m {
        case .daily: schedule = .daily
        case .alternate: schedule = .everyNDays(2, anchor: SupplementSchedule.anchor(for: Date()))
        case .days: schedule = .days([Calendar.current.component(.weekday, from: Date())])
        }
    }

    static func letter(_ weekday: Int) -> String {
        String(Calendar.current.veryShortWeekdaySymbols[weekday - 1])
    }
}

struct WeekdayToggle: View {
    let letter: String
    let on: Bool
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            Text(letter)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(on ? Color.white : Theme.textSecondary)
                .frame(width: 36, height: 36)
                .background(on ? Theme.accent : Theme.cardBackgroundElevated, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
    }
}
