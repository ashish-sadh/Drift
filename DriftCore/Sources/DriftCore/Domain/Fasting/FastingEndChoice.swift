import Foundation

/// "I forgot to end my fast" (operator 2026-12-02: when a fast accidentally
/// goes over because you forgot to end it, make it easy to correct WHILE
/// ending it). Ending a fast well past its goal asks when it really ended,
/// offering the likely answers as one-tap choices instead of a bare time
/// picker: when you first logged food, when you hit your goal, or now.
public struct FastingEndOption: Identifiable, Equatable, Sendable {
    public enum Kind: String, Sendable { case firstMeal, goal, now }
    public let kind: Kind
    public let date: Date
    /// "Poha" for the first-meal option.
    public let detail: String?
    public var id: String { kind.rawValue }
}

public enum FastingEndChoice {

    /// How far past the goal before ending asks "when did it really end?".
    /// Under this, ending just ends — no extra tap for a normal fast.
    public static let overdueSlack: TimeInterval = 2 * 3600

    public static func isOverdue(_ fast: FastingSession, now: Date = Date()) -> Bool {
        fast.isActive && fast.elapsed(now: now) >= fast.targetSeconds + overdueSlack
    }

    /// The one-tap answers, most likely first: the first real food logged
    /// after the fast began (that IS when it ended), the goal moment, now.
    /// Options within 10 minutes of now are dropped ("now" covers them), and
    /// the goal option is dropped when the first meal sits on top of it.
    public static func options(for fast: FastingSession, now: Date = Date(),
                               firstMeal: (name: String, at: Date)?) -> [FastingEndOption] {
        var out: [FastingEndOption] = []
        let goal = fast.startDate.addingTimeInterval(fast.targetSeconds)
        if let meal = firstMeal, meal.at > fast.startDate, meal.at < now.addingTimeInterval(-10 * 60) {
            out.append(FastingEndOption(kind: .firstMeal, date: meal.at, detail: meal.name))
        }
        if goal < now.addingTimeInterval(-10 * 60),
           !out.contains(where: { abs($0.date.timeIntervalSince(goal)) < 5 * 60 }) {
            out.append(FastingEndOption(kind: .goal, date: goal, detail: nil))
        }
        out.append(FastingEndOption(kind: .now, date: now, detail: nil))
        return out
    }

    /// The first real food (over the fast-safe line) eaten after `start`, from
    /// the diary. Reads only the days the fast spans.
    public static func firstMeal(after start: Date, now: Date = Date(),
                                 db: AppDatabase = .shared) -> (name: String, at: Date)? {
        let iso = ISO8601DateFormatter()
        let from = DateFormatters.dateOnly.string(from: start.addingTimeInterval(-86_400))
        let entries = (try? db.fetchFoodEntries(fromDate: from)) ?? []
        var best: (name: String, at: Date)?
        for e in entries where e.calories * max(e.servings, 0) > FastingFoodGuard.fastSafeCalories {
            guard let at = iso.date(from: e.loggedAt), at > start, at <= now else { continue }
            if best == nil || at < best!.at { best = (e.foodName, at) }
        }
        return best
    }
}
