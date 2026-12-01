import Foundation

// Fasting progression (operator 2026-12-01): make it engaging to keep a streak,
// let people start where they're comfortable (a 10h fast is a full success at
// level 10h), nudge them up toward a long-term goal, and tell them when to stop
// eating. Everything here is pure (dates + history in, values out) so the
// rules are Tier-0 tested; the UI and notification layers only display it.

/// One day in the "don't break the chain" week row.
public enum FastingDayState: Equatable, Sendable {
    /// A fast that reached its goal ended this day.
    case done
    /// Missed, but covered by the week's one free skip — the streak survives.
    case rest
    /// Missed and not covered.
    case missed
    /// Today, nothing finished yet — still open.
    case pending
    /// Later this week.
    case future
}

public struct FastingStreak: Equatable, Sendable {
    /// Days with a completed fast in the current run (rest days don't add).
    public var days: Int
    /// Missed days the weekly skip covered, start-of-day.
    public var restDays: Set<Date>
}

/// Milestones worth celebrating. Honest ones — earned by fasting, never bought.
public enum FastingBadge: String, CaseIterable, Sendable, Identifiable {
    case firstFast, streak3, streak7, streak14, streak30, first16h, first24h

    public var id: String { rawValue }

    public var emoji: String {
        switch self {
        case .firstFast: return "🌱"
        case .streak3: return "🔥"
        case .streak7: return "⭐️"
        case .streak14: return "💎"
        case .streak30: return "👑"
        case .first16h: return "💪"
        case .first24h: return "🏆"
        }
    }

    public var title: String {
        switch self {
        case .firstFast: return "First fast"
        case .streak3: return "3-day streak"
        case .streak7: return "7-day streak"
        case .streak14: return "14-day streak"
        case .streak30: return "30-day streak"
        case .first16h: return "First 16 hours"
        case .first24h: return "First full day"
        }
    }
}

public enum FastingProgress {

    /// Fasts at your current level needed before Drift suggests the next hour.
    public static let fastsPerLevel = 3
    /// Default first meal when the food log can't tell us (9:00).
    public static let defaultFirstMealMinute = 9 * 60
    /// Evening nudge lead time before the "finish eating by" moment.
    public static let kitchenNudgeLead: TimeInterval = 3600
    public static let kitchenNudgeID = "drift.fast.kitchen"

    // MARK: - Streak

    /// Days on which a fast that REACHED ITS OWN GOAL ended. A 10h fast at
    /// level 10h counts — the goal is yours, not a fixed 16h.
    static func doneDays(_ history: [FastingSession], calendar: Calendar) -> Set<Date> {
        Set(history.filter { !$0.isActive && $0.reachedGoal() }
            .compactMap { $0.endDate.map { calendar.startOfDay(for: $0) } })
    }

    /// Current streak with one free skip per calendar week: a single missed
    /// day in a week becomes a "rest" day and the run continues; a second miss
    /// in the same week (or a miss with nothing before it) ends it. Today
    /// doesn't break anything until it's over.
    public static func streak(history: [FastingSession], now: Date = Date(),
                              calendar: Calendar = .current) -> FastingStreak {
        let done = doneDays(history, calendar: calendar)
        guard let earliest = done.min() else { return FastingStreak(days: 0, restDays: []) }
        var day = calendar.startOfDay(for: now)
        if !done.contains(day), let y = calendar.date(byAdding: .day, value: -1, to: day) { day = y }
        var count = 0
        var rest = Set<Date>()
        var skipWeeks = Set<Date>()
        while day >= earliest {
            if done.contains(day) {
                count += 1
            } else {
                let week = calendar.dateInterval(of: .weekOfYear, for: day)?.start ?? day
                // A skip only bridges to an EARLIER done day, once per week.
                guard !skipWeeks.contains(week), done.contains(where: { $0 < day }) else { break }
                skipWeeks.insert(week)
                rest.insert(day)
            }
            guard let prev = calendar.date(byAdding: .day, value: -1, to: day) else { break }
            day = prev
        }
        // A skip with no done day after it isn't part of a run.
        if count == 0 { rest.removeAll() }
        return FastingStreak(days: count, restDays: rest)
    }

    /// The current calendar week, first day first, for the chain row.
    public static func week(history: [FastingSession], now: Date = Date(),
                            calendar: Calendar = .current) -> [(day: Date, state: FastingDayState)] {
        let done = doneDays(history, calendar: calendar)
        let rest = streak(history: history, now: now, calendar: calendar).restDays
        let today = calendar.startOfDay(for: now)
        guard let start = calendar.dateInterval(of: .weekOfYear, for: now)?.start else { return [] }
        return (0..<7).compactMap { i -> (Date, FastingDayState)? in
            guard let d = calendar.date(byAdding: .day, value: i, to: start) else { return nil }
            let state: FastingDayState
            if done.contains(d) { state = .done }
            else if d == today { state = .pending }
            else if d > today { state = .future }
            else if rest.contains(d) { state = .rest }
            else { state = .missed }
            return (d, state)
        }
    }

    // MARK: - Badges

    /// Every badge the history has earned.
    public static func badges(history: [FastingSession],
                              calendar: Calendar = .current) -> [FastingBadge] {
        let finished = history.filter { !$0.isActive }
        guard !finished.isEmpty else { return [] }
        var out: [FastingBadge] = [.firstFast]
        let best = bestStreak(history: history, calendar: calendar)
        if best >= 3 { out.append(.streak3) }
        if best >= 7 { out.append(.streak7) }
        if best >= 14 { out.append(.streak14) }
        if best >= 30 { out.append(.streak30) }
        let longest = finished.map { $0.elapsed() }.max() ?? 0
        if longest >= 16 * 3600 { out.append(.first16h) }
        if longest >= 24 * 3600 { out.append(.first24h) }
        return out
    }

    /// Longest run ever (same skip rule), so a badge, once earned, stays.
    static func bestStreak(history: [FastingSession], calendar: Calendar) -> Int {
        let done = doneDays(history, calendar: calendar).sorted()
        var best = 0
        for d in done {
            // Evaluate the streak as of each done day's evening.
            let s = streak(history: history.filter { ($0.endDate ?? .distantFuture) <= d.addingTimeInterval(86_399) },
                           now: d, calendar: calendar)
            best = max(best, s.days)
        }
        return best
    }

    /// What finishing this fast just unlocked — for the celebration.
    public static func newBadges(before: [FastingSession], after: [FastingSession],
                                 calendar: Calendar = .current) -> [FastingBadge] {
        let had = Set(badges(history: before, calendar: calendar))
        return badges(history: after, calendar: calendar).filter { !had.contains($0) }
    }

    // MARK: - Levels

    /// Suggest the next hour once you've hit your current level
    /// `fastsPerLevel` times since it was set (and you're below your long-term
    /// goal). nil = no suggestion. Never automatic — the user taps to accept.
    public static func levelUpSuggestion(history: [FastingSession], levelHours: Int,
                                         goalHours: Int, levelSince: Date?) -> Int? {
        guard levelHours < goalHours else { return nil }
        let hits = hitsAtLevel(history: history, levelHours: levelHours, levelSince: levelSince)
        return hits >= fastsPerLevel ? levelHours + 1 : nil
    }

    /// Fasts since the level was set that lasted at least the level — the
    /// count behind "2 more 13h fasts to unlock 14h".
    public static func hitsAtLevel(history: [FastingSession], levelHours: Int, levelSince: Date?) -> Int {
        let since = levelSince ?? .distantPast
        return history.filter {
            !$0.isActive && ($0.endDate ?? .distantPast) > since
                && $0.elapsed() >= Double(levelHours) * 3600
        }.count
    }

    /// 0…1 along the ladder from where you started to your long-term goal.
    public static func ladderProgress(levelHours: Int, startHours: Int, goalHours: Int) -> Double {
        guard goalHours > startHours else { return 1 }
        return min(1, max(0, Double(levelHours - startHours) / Double(goalHours - startHours)))
    }

    // MARK: - When to stop eating

    /// Typical first meal of the day, minutes after midnight: the median of
    /// each day's earliest logged entry. nil when fewer than 3 days are logged
    /// — the caller then ASSUMES `defaultFirstMealMinute` and must say so
    /// rather than claim "you usually…".
    public static func typicalFirstMealMinute(mealTimes: [Date],
                                              calendar: Calendar = .current) -> Int? {
        var firstByDay: [Date: Int] = [:]
        for t in mealTimes {
            let day = calendar.startOfDay(for: t)
            let c = calendar.dateComponents([.hour, .minute], from: t)
            let m = (c.hour ?? 0) * 60 + (c.minute ?? 0)
            // Ignore after-midnight snacks as "first meal" candidates.
            guard m >= 4 * 60 else { continue }
            firstByDay[day] = min(firstByDay[day] ?? .max, m)
        }
        let sorted = firstByDay.values.sorted()
        guard sorted.count >= 3 else { return nil }
        return sorted[sorted.count / 2]
    }

    /// The latest time to finish eating today so a `targetHours` fast ends at
    /// tomorrow's usual first meal. E.g. 9:00 breakfast, 13h → 8:00 PM.
    public static func finishEatingBy(targetHours: Int, firstMealMinute: Int, now: Date = Date(),
                                      calendar: Calendar = .current) -> Date {
        let today = calendar.startOfDay(for: now)
        let tomorrowMeal = calendar.date(byAdding: .minute, value: 24 * 60 + firstMealMinute, to: today) ?? now
        return tomorrowMeal.addingTimeInterval(-Double(targetHours) * 3600)
    }

    /// The evening "kitchen closes in an hour" nudge, if it's still ahead.
    public static func kitchenNudge(targetHours: Int, firstMealMinute: Int, fasting: Bool,
                                    now: Date = Date(), calendar: Calendar = .current) -> FastingReminder? {
        guard !fasting, targetHours <= 24 else { return nil }   // long fasts plan themselves
        let by = finishEatingBy(targetHours: targetHours, firstMealMinute: firstMealMinute,
                                now: now, calendar: calendar)
        let fire = by.addingTimeInterval(-kitchenNudgeLead)
        guard fire > now else { return nil }
        let f = DateFormatter()
        f.dateFormat = "h:mm a"
        f.timeZone = calendar.timeZone
        return FastingReminder(id: kitchenNudgeID, fireAt: fire,
                               title: "Kitchen closes in an hour 🍽️",
                               body: "Finish eating by \(f.string(from: by)) for your \(targetHours)h fast. Start it in Drift when you're done.")
    }
}
