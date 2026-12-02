import Foundation

/// How often a supplement is taken (operator 2026-12-02: "some may be followed
/// more often at some frequency and schedule"). Stored as a short string in
/// `supplement.schedule`; nil = daily, so every supplement that existed before
/// the column keeps meaning exactly what it meant.
///
/// The one question the app asks of it: is this due on a given day? Today's
/// check strip shows only what's due, so a weekly Vitamin D3 60K sachet sits
/// quietly until its day instead of reading as "not taken" six days a week.
public enum SupplementSchedule: Equatable, Sendable, Hashable {
    case daily
    /// Calendar weekdays, 1 = Sunday … 7 = Saturday.
    case days(Set<Int>)
    /// Every N days, counted from `anchor` (yyyy-MM-dd, the day it was set).
    case everyNDays(Int, anchor: String)

    // MARK: - Storage

    public init(raw: String?) {
        guard let raw, !raw.isEmpty else { self = .daily; return }
        let parts = raw.split(separator: ":").map(String.init)
        switch parts.first {
        case "days":
            let set = Set((parts.count > 1 ? parts[1] : "").split(separator: ",").compactMap { Int($0) }
                .filter { (1...7).contains($0) })
            self = set.isEmpty || set.count == 7 ? .daily : .days(set)
        case "every":
            let n = parts.count > 1 ? Int(parts[1]) ?? 1 : 1
            let anchor = parts.count > 2 ? parts[2] : ""
            self = n <= 1 || anchor.isEmpty ? .daily : .everyNDays(n, anchor: anchor)
        default:
            self = .daily
        }
    }

    /// nil for daily — the column's "nothing special" value.
    public var raw: String? {
        switch self {
        case .daily: return nil
        case .days(let set):
            return set.count == 7 || set.isEmpty ? nil : "days:" + set.sorted().map(String.init).joined(separator: ",")
        case .everyNDays(let n, let anchor):
            return n <= 1 ? nil : "every:\(n):\(anchor)"
        }
    }

    // MARK: - Due

    public func isDue(on date: Date, calendar: Calendar = .current) -> Bool {
        switch self {
        case .daily:
            return true
        case .days(let set):
            return set.contains(calendar.component(.weekday, from: date))
        case .everyNDays(let n, let anchor):
            guard let a = Self.parseDay(anchor, calendar: calendar) else { return true }
            let d = calendar.dateComponents([.day], from: a, to: calendar.startOfDay(for: date)).day ?? 0
            return ((d % n) + n) % n == 0
        }
    }

    // MARK: - Display

    /// "Daily", "Every other day", "Every 3 days", "Weekly · Sun",
    /// "Weekdays", "Mon, Wed, Fri".
    public func label(calendar: Calendar = .current) -> String {
        switch self {
        case .daily:
            return "Daily"
        case .everyNDays(let n, _):
            return n == 2 ? "Every other day" : "Every \(n) days"
        case .days(let set):
            if set == [2, 3, 4, 5, 6] { return "Weekdays" }
            if set == [1, 7] { return "Weekends" }
            let names = calendar.shortWeekdaySymbols
            let ordered = set.sorted { Self.mondayFirst($0) < Self.mondayFirst($1) }
                .map { names[$0 - 1] }
            return set.count == 1 ? "Weekly · \(ordered[0])" : ordered.joined(separator: ", ")
        }
    }

    /// Monday-first ordering for display (1 = Sunday sorts last).
    static func mondayFirst(_ weekday: Int) -> Int { weekday == 1 ? 8 : weekday }

    static func parseDay(_ s: String, calendar: Calendar) -> Date? {
        let p = s.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: p[0], month: p[1], day: p[2]))
    }

    /// The anchor string for "starting today".
    public static func anchor(for date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 2000, c.month ?? 1, c.day ?? 1)
    }
}

/// A one-tap preset in the Add sheet: common supplements with a sensible
/// amount and schedule. Indian-first (tenet): the weekly D3 60K sachet and
/// iron-folic acid sit next to creatine and fish oil.
public struct SupplementPreset: Sendable, Hashable, Identifiable {
    public let name: String
    public let dosage: String
    public let unit: String
    /// Taken once a week (on the day it's added) instead of daily.
    public let weekly: Bool
    public var id: String { name }

    public init(_ name: String, _ dosage: String, _ unit: String, weekly: Bool = false) {
        self.name = name; self.dosage = dosage; self.unit = unit; self.weekly = weekly
    }

    /// The schedule this preset starts with, anchored on `date`'s weekday.
    public func schedule(startingOn date: Date = Date(), calendar: Calendar = .current) -> SupplementSchedule {
        weekly ? .days([calendar.component(.weekday, from: date)]) : .daily
    }

    public static let common: [SupplementPreset] = [
        SupplementPreset("Multivitamin", "1", "tablet"),
        SupplementPreset("Vitamin D3 60K", "60000", "IU", weekly: true),
        SupplementPreset("Vitamin D3", "2000", "IU"),
        SupplementPreset("Vitamin B12", "1500", "mcg"),
        SupplementPreset("Omega 3 (Fish Oil)", "1000", "mg"),
        SupplementPreset("Creatine", "5", "g"),
        SupplementPreset("Whey Protein", "1", "scoop"),
        SupplementPreset("Magnesium Glycinate", "400", "mg"),
        SupplementPreset("Iron + Folic Acid", "1", "tablet"),
        SupplementPreset("Calcium + D3", "500", "mg"),
        SupplementPreset("Zinc", "25", "mg"),
        SupplementPreset("Vitamin C", "500", "mg"),
        SupplementPreset("Electrolytes", "1", "packet"),
        SupplementPreset("Ashwagandha", "600", "mg"),
        SupplementPreset("Probiotic", "1", "capsule"),
        SupplementPreset("Biotin", "5000", "mcg"),
        SupplementPreset("Collagen", "10", "g"),
        SupplementPreset("Turmeric / Curcumin", "500", "mg"),
        SupplementPreset("Melatonin", "3", "mg"),
        SupplementPreset("Psyllium (Isabgol)", "1", "tsp"),
    ]
}
