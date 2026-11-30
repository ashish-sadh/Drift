import Foundation
import GRDB

/// A preset fasting window — "16:8" is 16h fasting, 8h eating.
public struct FastingPlan: Sendable, Equatable, Identifiable {
    public let hours: Int
    public var id: Int { hours }
    public var targetMinutes: Int { hours * 60 }
    /// "16:8"; a 24h+ fast has no eating window, so it's just "24h".
    public var name: String { hours < 24 ? "\(hours):\(24 - hours)" : "\(hours)h" }

    public init(hours: Int) { self.hours = hours }

    /// Daily windows first, then extended fasts (operator 2026-11-30: "there
    /// is no more than 24 hr fast").
    public static let presets: [FastingPlan] = [13, 16, 18, 20, 24, 36, 48, 72].map(FastingPlan.init)

    /// Past a day — the screen shows a safety note for these.
    public var isExtended: Bool { hours > 24 }
    /// Past three days — the note becomes "medically supervised".
    public var isProlonged: Bool { hours > 72 }

    /// Hard ceiling for any fast Drift will time: 7 days. Beyond that it's a
    /// medical procedure, not something to track in a phone.
    public static let maxHours = 168
    public static let minHours = 12
    /// The custom stepper moves in half-day steps.
    public static let customStepHours = 12

    /// The custom stepper: snap onto the 12h grid in the direction of travel,
    /// then step, staying within 12h … 7 days. 16 → +12 → 24, 16 → −12 → 12,
    /// 24 → +12 → 36, 168 → +12 → 168.
    public static func stepped(from hours: Int, by delta: Int) -> Int {
        let step = customStepHours
        let onGrid = hours % step == 0
        let snapped: Int
        if onGrid { snapped = hours + delta }
        else if delta > 0 { snapped = (hours / step + 1) * step }
        else { snapped = (hours / step) * step }
        return min(maxHours, max(minHours, snapped))
    }

    /// Clamp any requested target into Drift's supported range.
    public static func clampedHours(_ h: Int) -> Int { min(maxHours, max(1, h)) }
    public static let defaultPlan = FastingPlan(hours: 16)
}

/// Where a fast is, for the ring and the encouragement copy. General
/// information, deliberately gentle — not medical advice (the fasting screen
/// says so).
public struct FastingStage: Sendable, Equatable {
    public let startHour: Int
    public let title: String
    public let detail: String
    /// Badge for the timeline graphic. Emoji, not SF Symbols: they render the
    /// same on iOS and Android with no icon-mapping gap.
    public let emoji: String

    public static let all: [FastingStage] = [
        .init(startHour: 0, title: "Fed", detail: "Your body is digesting your last meal.", emoji: "🍽️"),
        .init(startHour: 4, title: "Settling", detail: "Blood sugar is easing back toward baseline.", emoji: "📉"),
        .init(startHour: 8, title: "Post-meal", detail: "Your last meal is digested; your body starts drawing on stored energy.", emoji: "🔋"),
        .init(startHour: 12, title: "Fat-burning", detail: "Around now your body leans more on stored fat for fuel.", emoji: "🔥"),
        .init(startHour: 16, title: "Deep fast", detail: "This is the stretch a 16:8 plan aims for.", emoji: "💪"),
        .init(startHour: 18, title: "Ketones rising", detail: "Many people start producing more ketones around here.", emoji: "⚡"),
        .init(startHour: 24, title: "Autophagy", detail: "A full day. Autophagy — your cells' clean-up and recycling — is commonly said to ramp up around here, though most of the evidence comes from animal studies.", emoji: "♻️"),
        .init(startHour: 36, title: "Extended", detail: "A day and a half. Keep up water and electrolytes.", emoji: "🌙"),
        .init(startHour: 48, title: "Two days", detail: "48 hours. Listen to your body — stop if you feel unwell.", emoji: "🏔️"),
        .init(startHour: 72, title: "Three days", detail: "72 hours. Fasts this long are best done with medical guidance. Break it slowly, with something light.", emoji: "🏆"),
    ]

    /// The stage for `elapsed` seconds fasted.
    public static func at(elapsed: TimeInterval) -> FastingStage {
        let hours = elapsed / 3600
        return all.last { Double($0.startHour) <= hours } ?? all[0]
    }

    /// The next stage after `elapsed`, if any.
    public static func next(after elapsed: TimeInterval) -> FastingStage? {
        let hours = elapsed / 3600
        return all.first { Double($0.startHour) > hours }
    }
}

public struct FastingStats: Sendable, Equatable {
    public var completedCount: Int
    public var averageHours: Double
    public var longestHours: Double
    /// Consecutive days, ending today or yesterday, with a fast that reached
    /// its goal (attributed to the day it ENDED).
    public var streakDays: Int
}

/// One scheduled encouragement notification for a running fast.
public struct FastingReminder: Sendable, Equatable {
    public let id: String
    public let fireAt: Date
    public let title: String
    public let body: String
}

public enum FastingError: Error, Equatable {
    case alreadyFasting
    case notFasting
    case startInFuture
}

/// Start / end / edit fasts and read history. Local-only.
public enum FastingService {

    public static func current(db: AppDatabase = .shared) throws -> FastingSession? {
        try db.reader.read { conn in
            try FastingSession
                .filter(Column("ended_at") == nil)
                .order(Column("started_at").desc)
                .fetchOne(conn)
        }
    }

    @discardableResult
    public static func start(targetMinutes: Int, at start: Date = Date(),
                             now: Date = Date(), db: AppDatabase = .shared) throws -> FastingSession {
        guard try current(db: db) == nil else { throw FastingError.alreadyFasting }
        guard start <= now.addingTimeInterval(60) else { throw FastingError.startInFuture }
        var session = FastingSession(startedAt: start, targetMinutes: clampTarget(targetMinutes),
                                     createdAt: now)
        session.id = try db.writer.write { conn -> Int64 in
            try session.insert(conn)
            return conn.lastInsertedRowID
        }
        return session
    }

    /// End the running fast at `at` (now by default). Returns the finished fast.
    @discardableResult
    public static func end(at end: Date = Date(), db: AppDatabase = .shared) throws -> FastingSession {
        guard var session = try current(db: db) else { throw FastingError.notFasting }
        session.endedAt = FastingSession.iso(max(end, session.startDate))
        try db.writer.write { try session.update($0) }
        return session
    }

    /// "I actually started at 8pm" — move the running fast's start.
    @discardableResult
    public static func updateStart(to start: Date, now: Date = Date(),
                                   db: AppDatabase = .shared) throws -> FastingSession {
        guard var session = try current(db: db) else { throw FastingError.notFasting }
        guard start <= now.addingTimeInterval(60) else { throw FastingError.startInFuture }
        session.startedAt = FastingSession.iso(start)
        try db.writer.write { try session.update($0) }
        return session
    }

    @discardableResult
    public static func updateTarget(minutes: Int, db: AppDatabase = .shared) throws -> FastingSession {
        guard var session = try current(db: db) else { throw FastingError.notFasting }
        session.targetMinutes = clampTarget(minutes)
        try db.writer.write { try session.update($0) }
        return session
    }

    /// Throw away the running fast (a mis-tap on Start). Only ever touches the
    /// ACTIVE row — finished fasts are history and are never deleted here.
    public static func discardActive(db: AppDatabase = .shared) throws {
        guard let session = try current(db: db), let id = session.id else { return }
        _ = try db.writer.write { try FastingSession.deleteOne($0, key: id) }
    }

    /// Finished fasts, newest first.
    public static func history(limit: Int = 30, db: AppDatabase = .shared) throws -> [FastingSession] {
        try db.reader.read { conn in
            try FastingSession
                .filter(Column("ended_at") != nil)
                .order(Column("started_at").desc)
                .limit(limit)
                .fetchAll(conn)
        }
    }

    /// Pure: summary numbers over finished fasts.
    public static func stats(for history: [FastingSession], now: Date = Date(),
                             calendar: Calendar = .current) -> FastingStats {
        let done = history.filter { !$0.isActive }
        let hours = done.map { $0.elapsed() / 3600 }
        let avg = hours.isEmpty ? 0 : hours.reduce(0, +) / Double(hours.count)

        let goalDays = Set(done.filter { $0.reachedGoal() }
            .compactMap { $0.endDate.map { calendar.startOfDay(for: $0) } })
        var streak = 0
        var day = calendar.startOfDay(for: now)
        // Today may not have a finished fast yet — let the streak start yesterday.
        if !goalDays.contains(day), let yesterday = calendar.date(byAdding: .day, value: -1, to: day) {
            day = yesterday
        }
        while goalDays.contains(day) {
            streak += 1
            guard let prev = calendar.date(byAdding: .day, value: -1, to: day) else { break }
            day = prev
        }
        return FastingStats(completedCount: done.count, averageHours: avg,
                            longestHours: hours.max() ?? 0, streakDays: streak)
    }

    /// Pure: the encouragement notifications for a running fast — halfway, the
    /// stage milestones that fall before the goal, and the goal itself. Only
    /// ones still in the future. Ids are stable per fast so re-planning after
    /// an edit replaces rather than duplicates.
    public static func reminders(for session: FastingSession, now: Date = Date()) -> [FastingReminder] {
        guard session.isActive else { return [] }
        let start = session.startDate
        let target = session.targetSeconds
        let key = session.id.map(String.init) ?? "current"
        var out: [FastingReminder] = []

        let half = start.addingTimeInterval(target / 2)
        out.append(.init(id: "drift.fast.\(key).half", fireAt: half,
                         title: "Halfway there 💪",
                         body: "\(formatHours(target / 2)) down, \(formatHours(target / 2)) to go."))

        for stage in FastingStage.all where stage.startHour >= 12 {
            let t = TimeInterval(stage.startHour) * 3600
            // Skip stages that land at/after the goal (the goal alert covers it)
            // or within 30 min of halfway (one buzz is enough).
            guard t < target, abs(t - target / 2) > 1800 else { continue }
            out.append(.init(id: "drift.fast.\(key).h\(stage.startHour)",
                             fireAt: start.addingTimeInterval(t),
                             title: "\(stage.startHour) hours · \(stage.title)",
                             body: stage.detail))
        }

        out.append(.init(id: "drift.fast.\(key).goal", fireAt: start.addingTimeInterval(target),
                         title: "You hit your \(formatHours(target)) fast 🎉",
                         body: "Nicely done. End your fast in Drift whenever you're ready."))

        return out.filter { $0.fireAt > now }.sorted { $0.fireAt < $1.fireAt }
    }

    /// One line of AI-coach context: the running fast, else the last 7 days.
    /// Read-only by design (operator 2026-11-29) — chat answers questions
    /// about fasting; starting/ending stays in the app. nil = nothing to say.
    public static func contextLine(current: FastingSession?, history: [FastingSession],
                                   now: Date = Date()) -> String? {
        if let s = current {
            let e = s.elapsed(now: now)
            let stage = FastingStage.at(elapsed: e)
            let goal = s.reachedGoal(now: now)
                ? "goal of \(formatHours(s.targetSeconds)) reached"
                : "\(formatHours(s.targetSeconds - e)) to the \(formatHours(s.targetSeconds)) goal"
            return "Fasting now: \(formatHours(e)) in (\(stage.title) stage), \(goal)."
        }
        let week = history.filter { ($0.endDate ?? .distantPast) > now.addingTimeInterval(-7 * 86_400) }
        guard !week.isEmpty else { return nil }
        let hit = week.filter { $0.reachedGoal() }.count
        let avg = week.map { $0.elapsed() }.reduce(0, +) / Double(week.count)
        return "Fasting last 7 days: \(week.count) \(week.count == 1 ? "fast" : "fasts"), average \(formatHours(avg)), \(hit) hit their goal. Not fasting right now."
    }

    /// 1 hour … 7 days.
    static func clampTarget(_ minutes: Int) -> Int {
        min(FastingPlan.maxHours * 60, max(60, minutes))
    }

    /// "16h" / "16h 30m" / "45m".
    public static func formatHours(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded()) / 60
        let h = total / 60, m = total % 60
        if h == 0 { return "\(m)m" }
        return m == 0 ? "\(h)h" : "\(h)h \(m)m"
    }

    /// "3:42:10" style clock for the ring.
    public static func clock(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds))
        return String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60)
    }
}
