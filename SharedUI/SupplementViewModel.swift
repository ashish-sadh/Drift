import Foundation
import DriftCore
import Observation

@MainActor
@Observable
final class SupplementViewModel {
    private let database: AppDatabase

    var supplements: [Supplement] = []
    var todayLogs: [Int64: SupplementLog] = [:]
    var selectedDate: Date = Date()
    var consistencyData: [DayConsistency] = []

    struct DayConsistency: Identifiable {
        let id: String // date string
        let date: Date
        let taken: Int
        let total: Int
        var ratio: Double { total > 0 ? Double(taken) / Double(total) : 0 }
    }

    var dateString: String { DateFormatters.dateOnly.string(from: selectedDate) }
    /// What's on today's checklist — a weekly or every-other-day supplement
    /// only on its day. Due first in `supplements` order.
    var dueToday: [Supplement] { supplements.filter { $0.isDue(on: selectedDate) } }
    var takenCount: Int { dueToday.filter { isTaken($0.id ?? 0) }.count }
    var totalCount: Int { dueToday.count }

    // Streak: consecutive days with all supplements taken
    var currentStreak: Int {
        var streak = 0
        let cal = Calendar.current
        // Walk backwards from today
        for dayOffset in 0..<60 {
            guard let date = cal.date(byAdding: .day, value: -dayOffset, to: Date()) else { break }
            let dateStr = DateFormatters.dateOnly.string(from: date)
            if let day = consistencyData.first(where: { $0.id == dateStr }) {
                if day.ratio >= 1.0 { streak += 1 } else { break }
            } else {
                break // no data = streak broken
            }
        }
        return streak
    }

    // Last 30 days average
    var thirtyDayAverage: Double {
        let recent = consistencyData.suffix(30)
        guard !recent.isEmpty else { return 0 }
        return recent.map(\.ratio).reduce(0, +) / Double(recent.count)
    }

    init(database: AppDatabase = .shared) {
        self.database = database
    }

    /// The single funnel every mutation on this screen routes through —
    /// `toggleTaken`, `copyYesterday`, `addCustomSupplement`, the row's ⊗
    /// delete and the edit sheet's save all end here, as does the initial
    /// `onAppear` load.
    ///
    /// The kick is what makes those mutations VISIBLE on Android (#1257). The
    /// writes always landed — a tapped row really did log, a tapped Add really
    /// did insert — but bridged `@Observable` writes never schedule a Compose
    /// recomposition, so the list, the `0/N taken today` counter and the streak
    /// all sat on stale data until the sheet was closed and reopened. A
    /// dead-looking Add button then invites a second tap, and every tap inserts
    /// another row: this repaint gap is what produced the duplicate Creatine
    /// rows that leaked into the Today nudge and from there into the Coach
    /// prompt. Kick LAST, so the recomposition composes against freshly loaded
    /// data, and OUTSIDE the `do/catch` so a failed load repaints too — frozen
    /// stale state on the error path is the same lie. nil on iOS by
    /// construction (#1180/#1254 precedent), so no gate.
    func loadSupplements() {
        do {
            let all = try database.fetchActiveSupplements()
            // Today's first; the rest keep their order below.
            supplements = all.filter { $0.isDue(on: selectedDate) } + all.filter { !$0.isDue(on: selectedDate) }
            let logs = try database.fetchSupplementLogs(for: dateString)
            todayLogs = Dictionary(uniqueKeysWithValues: logs.compactMap { ($0.supplementId, $0) })
            loadConsistency()
        } catch {
            Log.supplements.error("Failed to load: \(error.localizedDescription)")
        }
        DriftPlatform.uiRefreshKick?()
    }

    func loadConsistency() {
        do {
            let cal = Calendar.current
            let endDate = Date()
            guard let startDate = cal.date(byAdding: .day, value: -59, to: endDate) else { return }
            let startStr = DateFormatters.dateOnly.string(from: startDate)
            let endStr = DateFormatters.dateOnly.string(from: endDate)

            let allLogs = try database.fetchSupplementLogs(from: startStr, to: endStr)

            let scheduleByID = Dictionary(uniqueKeysWithValues: supplements.compactMap { s in
                s.id.map { ($0, s.parsedSchedule) } })
            // Group logs by date, and infer when each supplement started being tracked (its
            // earliest log in the window). #989: applying today's supplement COUNT to all 60
            // past days made adding a new supplement retroactively tank historical adherence.
            var byDate: [String: Int] = [:] // date -> count taken
            var firstSeen: [Int64: String] = [:] // supplementId -> earliest log date
            for log in allLogs {
                if log.taken { byDate[log.date, default: 0] += 1 }
                if let seen = firstSeen[log.supplementId] { firstSeen[log.supplementId] = min(seen, log.date) }
                else { firstSeen[log.supplementId] = log.date }
            }

            // Build 60-day grid — each day's total is the supplements already tracked by then.
            var days: [DayConsistency] = []
            for dayOffset in (0..<60).reversed() {
                guard let date = cal.date(byAdding: .day, value: -dayOffset, to: endDate) else { continue }
                let dateStr = DateFormatters.dateOnly.string(from: date)
                let taken = byDate[dateStr] ?? 0
                // Only supplements tracked by then AND due that day — a weekly
                // sachet doesn't count against the six days it isn't taken.
                let activeTotal = firstSeen.reduce(0) { acc, kv in
                    acc + (kv.value <= dateStr && (scheduleByID[kv.key]?.isDue(on: date) ?? true) ? 1 : 0)
                }
                days.append(DayConsistency(id: dateStr, date: date, taken: taken, total: max(activeTotal, taken)))
            }
            consistencyData = days
        } catch {
            Log.supplements.error("Failed to load consistency: \(error.localizedDescription)")
        }
    }

    func toggleTaken(supplementId: Int64) {
        if !isTaken(supplementId) { FeatureUsage.record(TelemetryEvent.supplementTaken) }
        do {
            try database.toggleSupplementTaken(supplementId: supplementId, date: dateString)
            loadSupplements()
        } catch {
            Log.supplements.error("Failed to toggle: \(error.localizedDescription)")
        }
    }

    /// Check if yesterday had supplements taken (for "Same as yesterday" button)
    var yesterdayHadSupplements: Bool {
        guard let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: Date()) else { return false }
        let yesterdayStr = DateFormatters.dateOnly.string(from: yesterday)
        let logs = (try? database.fetchSupplementLogs(for: yesterdayStr)) ?? []
        return logs.contains(where: \.taken)
    }

    /// Copy yesterday's taken supplements to today
    func copyYesterday() {
        guard let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: Date()) else { return }
        let yesterdayStr = DateFormatters.dateOnly.string(from: yesterday)
        guard let logs = try? database.fetchSupplementLogs(for: yesterdayStr) else { return }
        for log in logs where log.taken {
            if !isTaken(log.supplementId) {
                do {
                    try database.toggleSupplementTaken(supplementId: log.supplementId, date: dateString)
                } catch {
                    Log.supplements.error("Copy yesterday failed: \(error.localizedDescription)")
                }
            }
        }
        loadSupplements()
    }

    /// Already in the stack (case-insensitive) — the Add sheet shows these ticked.
    func isAdded(_ name: String) -> Bool {
        supplements.contains { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    func addPreset(_ preset: SupplementPreset) {
        guard !isAdded(preset.name) else { return }
        addCustomSupplement(name: preset.name, dosage: preset.dosage, unit: preset.unit,
                            schedule: preset.schedule())
    }

    func addCustomSupplement(name: String, dosage: String?, unit: String?, dailyDoses: Int = 1,
                             schedule: SupplementSchedule = .daily) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !isAdded(name) else { return }
        do {
            var s = Supplement(name: name, dosage: dosage, unit: unit, sortOrder: supplements.count,
                               dailyDoses: dailyDoses, schedule: schedule.raw)
            try database.saveSupplement(&s)
            loadSupplements()
        } catch {
            Log.supplements.error("Failed to add: \(error.localizedDescription)")
        }
    }

    func isTaken(_ supplementId: Int64) -> Bool {
        todayLogs[supplementId]?.taken ?? false
    }
}
