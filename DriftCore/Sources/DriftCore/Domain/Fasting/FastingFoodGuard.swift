import Foundation

/// "You logged food while fasting — end the fast?" (operator 2026-12-01,
/// reversing the original "food logging leaves the fast alone").
///
/// Every diary write funnels through `AppDatabase.saveFoodEntry`, which asks
/// `shouldPrompt` and, when it says yes, hands the running fast + the meal's
/// time to `onFoodLoggedDuringFast` — set by the shared UI at launch on both
/// platforms. Nothing here ends a fast; the user decides.
public enum FastingFoodGuard {

    /// Calories at or below this don't break a fast in practice — black
    /// coffee, plain tea, water, a splash of lemon. They never prompt.
    public static let fastSafeCalories = 10.0

    /// UI hook: (the running fast, when the food was eaten).
    @MainActor public static var onFoodLoggedDuringFast: ((FastingSession, Date) -> Void)?

    /// Pure: prompt only for real food (> 10 kcal), during a running fast,
    /// eaten AFTER the fast began — backdating last night's dinner while
    /// fasting today shouldn't ask to end today's fast.
    public static func shouldPrompt(totalCalories: Double, fast: FastingSession?, eatenAt: Date) -> Bool {
        guard let fast, fast.isActive, totalCalories > fastSafeCalories else { return false }
        return eatenAt >= fast.startDate
    }

    /// Called by `AppDatabase.saveFoodEntry` for a NEW entry.
    static func entryLogged(_ entry: FoodEntry, db: AppDatabase) {
        let eatenAt = ISO8601DateFormatter().date(from: entry.loggedAt) ?? Date()
        guard let fast = try? FastingService.current(db: db),
              shouldPrompt(totalCalories: entry.calories * max(entry.servings, 0), fast: fast, eatenAt: eatenAt)
        else { return }
        Task { @MainActor in onFoodLoggedDuringFast?(fast, eatenAt) }
    }
}
