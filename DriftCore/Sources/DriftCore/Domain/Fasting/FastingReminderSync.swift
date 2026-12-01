import Foundation

/// Keeps the scheduled encouragement notifications in step with the running
/// fast: replan on start / edit, clear on end / discard. The WHAT and WHEN
/// live in `FastingService.reminders` (pure, Tier-0 tested); this only talks
/// to the platform seam.
public enum FastingReminderSync {

    /// Every id `reminders(for:)` could ever produce for this fast — so a
    /// replan after an edit (e.g. a longer target moves the 18h stage in or
    /// out) never leaves an orphan behind.
    public static func allIDs(sessionID: Int64?) -> [String] {
        let key = sessionID.map(String.init) ?? "current"
        let stages = FastingStage.all.filter { $0.startHour >= 12 }.map { "h\($0.startHour)" }
        return (["half", "goal"] + stages).map { "drift.fast.\(key).\($0)" }
    }

    @MainActor
    public static func replan(for session: FastingSession, now: Date = Date()) async {
        guard let notifier = DriftPlatform.notifier, notifier.supportsScheduling else { return }
        await notifier.cancel(ids: allIDs(sessionID: session.id))
        for r in FastingService.reminders(for: session, now: now) {
            await notifier.schedule(id: r.id, title: r.title, body: r.body, at: r.fireAt)
        }
    }

    @MainActor
    public static func clear(for session: FastingSession) async {
        guard let notifier = DriftPlatform.notifier, notifier.supportsScheduling else { return }
        await notifier.cancel(ids: allIDs(sessionID: session.id))
    }

    /// Plan (or clear) tonight's "kitchen closes in an hour" nudge for the
    /// current level. Called on launch, after a fast ends/starts, and when the
    /// level changes. Clears itself while a fast is running.
    @MainActor
    public static func planKitchenNudge(levelHours: Int, firstMealMinute: Int, fasting: Bool,
                                        now: Date = Date()) async {
        guard let notifier = DriftPlatform.notifier, notifier.supportsScheduling else { return }
        await notifier.cancel(ids: [FastingProgress.kitchenNudgeID])
        if let r = FastingProgress.kitchenNudge(targetHours: levelHours, firstMealMinute: firstMealMinute,
                                                fasting: fasting, now: now) {
            await notifier.schedule(id: r.id, title: r.title, body: r.body, at: r.fireAt)
        }
    }

    /// Typical first meal from the last two weeks of the food diary; nil when
    /// the diary is too thin to say.
    public static func typicalFirstMealMinute(now: Date = Date()) -> Int? {
        let from = DateFormatters.dateOnly.string(from: now.addingTimeInterval(-14 * 86_400))
        let entries = (try? AppDatabase.shared.fetchFoodEntries(fromDate: from)) ?? []
        let iso = ISO8601DateFormatter()
        return FastingProgress.typicalFirstMealMinute(mealTimes: entries.compactMap { iso.date(from: $0.loggedAt) })
    }
}
