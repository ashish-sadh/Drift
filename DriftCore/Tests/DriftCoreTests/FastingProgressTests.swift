import Foundation
import Testing
@testable import DriftCore

/// Tier 0 — fasting streak / levels / eat-by tips (operator 2026-12-01).
struct FastingProgressTests {
    var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        c.firstWeekday = 2   // Monday
        return c
    }()
    /// Wed 2026-12-02 20:00 UTC.
    let now = Date(timeIntervalSince1970: 1_796_241_600)

    func day(_ offset: Int) -> Date { cal.startOfDay(for: now).addingTimeInterval(Double(offset) * 86_400) }

    /// A fast ending at 9:00 on `day(offset)` that ran `hours` against `target`.
    func fast(_ offset: Int, hours: Double = 13, target: Int = 12) -> FastingSession {
        let end = day(offset).addingTimeInterval(9 * 3600)
        return FastingSession(startedAt: end.addingTimeInterval(-hours * 3600),
                              targetMinutes: target * 60, endedAt: end)
    }

    // MARK: streak

    @Test func consecutiveDaysCount() {
        let s = FastingProgress.streak(history: [fast(0), fast(-1), fast(-2)], now: now, calendar: cal)
        #expect(s.days == 3 && s.restDays.isEmpty)
    }

    /// Today not finished yet doesn't break yesterday's run.
    @Test func todayStillOpen() {
        let s = FastingProgress.streak(history: [fast(-1), fast(-2)], now: now, calendar: cal)
        #expect(s.days == 2)
    }

    /// One miss in a week is a rest day; the run continues.
    @Test func oneFreeSkipPerWeek() {
        let s = FastingProgress.streak(history: [fast(0), fast(-2), fast(-3)], now: now, calendar: cal)
        #expect(s.days == 3)
        #expect(s.restDays == [day(-1)])
    }

    /// A second miss in the same week ends the run.
    @Test func secondSkipSameWeekBreaks() {
        // Wed done, Tue missed (rest), Mon missed again (same week) → stops.
        let s = FastingProgress.streak(history: [fast(0), fast(-3), fast(-4)], now: now, calendar: cal)
        #expect(s.days == 1)
    }

    /// Breaking at 10h is a full success when 10h is your goal.
    @Test func shortFastCountsAtItsOwnLevel() {
        let s = FastingProgress.streak(history: [fast(0, hours: 10, target: 10)], now: now, calendar: cal)
        #expect(s.days == 1)
        let missed = FastingProgress.streak(history: [fast(0, hours: 10, target: 16)], now: now, calendar: cal)
        #expect(missed.days == 0)
    }

    @Test func weekRowStates() {
        let w = FastingProgress.week(history: [fast(-2), fast(-1)], now: now, calendar: cal)
        #expect(w.count == 7)
        #expect(w.map(\.state) == [.done, .done, .pending, .future, .future, .future, .future])
        let rested = FastingProgress.week(history: [fast(-2), fast(0)], now: now, calendar: cal)
        #expect(rested.map(\.state).prefix(3) == [.done, .rest, .done])
    }

    // MARK: badges

    @Test func badgesFollowHistory() {
        #expect(FastingProgress.badges(history: [], calendar: cal).isEmpty)
        let three = [fast(0), fast(-1), fast(-2, hours: 16.5)]
        let b = Set(FastingProgress.badges(history: three, calendar: cal))
        #expect(b == [.firstFast, .streak3, .first16h])
        let new = FastingProgress.newBadges(before: Array(three.dropFirst()), after: three, calendar: cal)
        #expect(new == [.streak3])
    }

    // MARK: levels

    @Test func levelUpAfterThreeHits() {
        let set = day(-10)
        let two = [fast(-1, hours: 12.5), fast(-2, hours: 12.1)]
        #expect(FastingProgress.levelUpSuggestion(history: two, levelHours: 12, goalHours: 16, levelSince: set) == nil)
        let three = two + [fast(-3, hours: 12)]
        #expect(FastingProgress.levelUpSuggestion(history: three, levelHours: 12, goalHours: 16, levelSince: set) == 13)
        // Fasts from before the level was set don't count toward it.
        #expect(FastingProgress.levelUpSuggestion(history: three, levelHours: 12, goalHours: 16, levelSince: day(-1)) == nil)
        // At the goal: no more nudging.
        #expect(FastingProgress.levelUpSuggestion(history: three, levelHours: 16, goalHours: 16, levelSince: set) == nil)
    }

    @Test func ladder() {
        #expect(FastingProgress.ladderProgress(levelHours: 13, startHours: 10, goalHours: 16) == 0.5)
        #expect(FastingProgress.ladderProgress(levelHours: 18, startHours: 10, goalHours: 16) == 1)
    }

    // MARK: eat-by

    @Test func typicalFirstMealIsTheMedianDailyFirst() {
        let samples: [(dayOffset: Int, minute: Int)] = [(-1, 540), (-1, 780), (-2, 510), (-3, 600), (-3, 120)]
        let times: [Date] = samples.map { s -> Date in
            day(s.dayOffset).addingTimeInterval(Double(s.minute) * 60)
        }
        // Per-day firsts: 9:00, 8:30, 10:00 (2am snack ignored) → median 9:00.
        #expect(FastingProgress.typicalFirstMealMinute(mealTimes: times, calendar: cal) == 9 * 60)
        #expect(FastingProgress.typicalFirstMealMinute(mealTimes: [day(-1)], calendar: cal) == nil)
    }

    @Test func finishEatingByLandsTheFastOnBreakfast() {
        let by = FastingProgress.finishEatingBy(targetHours: 13, firstMealMinute: 9 * 60, now: now, calendar: cal)
        #expect(by == day(0).addingTimeInterval(20 * 3600))     // 8:00 PM today
    }

    @Test func kitchenNudgeOnlyAheadAndNotWhileFasting() {
        let morning = day(0).addingTimeInterval(10 * 3600)
        let r = FastingProgress.kitchenNudge(targetHours: 13, firstMealMinute: 9 * 60, fasting: false,
                                             now: morning, calendar: cal)
        #expect(r?.fireAt == day(0).addingTimeInterval(19 * 3600))   // 7 PM, an hour before 8
        #expect(r?.id == FastingProgress.kitchenNudgeID)
        #expect(FastingProgress.kitchenNudge(targetHours: 13, firstMealMinute: 540, fasting: true,
                                             now: morning, calendar: cal) == nil)
        #expect(FastingProgress.kitchenNudge(targetHours: 13, firstMealMinute: 540, fasting: false,
                                             now: day(0).addingTimeInterval(19.5 * 3600), calendar: cal) == nil)
    }
}

/// Logging food mid-fast offers to end it (operator 2026-12-01).
struct FastingFoodGuardTests {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    var fast: FastingSession { FastingSession(id: 1, startedAt: t0, targetMinutes: 720) }

    @Test func realFoodDuringAFastPrompts() {
        #expect(FastingFoodGuard.shouldPrompt(totalCalories: 240, fast: fast, eatenAt: t0.addingTimeInterval(3600)))
    }

    @Test func blackCoffeeAndTeaNeverPrompt() {
        #expect(!FastingFoodGuard.shouldPrompt(totalCalories: 2, fast: fast, eatenAt: t0.addingTimeInterval(3600)))
        #expect(!FastingFoodGuard.shouldPrompt(totalCalories: 10, fast: fast, eatenAt: t0.addingTimeInterval(3600)))
    }

    @Test func noFastOrEndedFastNeverPrompts() {
        #expect(!FastingFoodGuard.shouldPrompt(totalCalories: 400, fast: nil, eatenAt: t0))
        let ended = FastingSession(id: 1, startedAt: t0, targetMinutes: 720, endedAt: t0.addingTimeInterval(9000))
        #expect(!FastingFoodGuard.shouldPrompt(totalCalories: 400, fast: ended, eatenAt: t0.addingTimeInterval(3600)))
    }

    /// Backdating last night's dinner while fasting today doesn't prompt.
    @Test func mealBeforeTheFastStartedDoesntPrompt() {
        #expect(!FastingFoodGuard.shouldPrompt(totalCalories: 600, fast: fast, eatenAt: t0.addingTimeInterval(-1800)))
    }

    /// The real save path calls the hook for a new entry logged mid-fast.
    @Test @MainActor func savingAMealMidFastFiresTheHook() async throws {
        let db = try AppDatabase.empty()
        try FastingService.start(targetMinutes: 720, at: Date().addingTimeInterval(-5 * 3600), db: db)
        var fired: Date?
        FastingFoodGuard.onFoodLoggedDuringFast = { _, at in fired = at }
        defer { FastingFoodGuard.onFoodLoggedDuringFast = nil }
        var meal = MealLog(date: DateFormatters.todayString, mealType: "breakfast")
        try db.saveMealLog(&meal)
        var entry = FoodEntry(mealLogId: meal.id ?? 0, foodName: "Poha", servingSizeG: 150, servings: 1, calories: 250,
                              loggedAt: ISO8601DateFormatter().string(from: Date()))
        try db.saveFoodEntry(&entry)
        try await Task.sleep(nanoseconds: 50_000_000)
        #expect(fired != nil)
    }
}

/// Ending a fast you forgot about: one-tap "when did it really end?" answers.
struct FastingEndChoiceTests {
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    func fast(hours: Int = 16) -> FastingSession { FastingSession(startedAt: start, targetMinutes: hours * 60) }

    @Test func onlyAsksWhenWellPastTheGoal() {
        let f = fast()
        #expect(!FastingEndChoice.isOverdue(f, now: start.addingTimeInterval(17 * 3600)), "an hour over just ends")
        #expect(FastingEndChoice.isOverdue(f, now: start.addingTimeInterval(19 * 3600)))
    }

    @Test func offersFirstMealThenGoalThenNow() {
        let now = start.addingTimeInterval(26 * 3600)
        let meal = start.addingTimeInterval(17 * 3600)
        let opts = FastingEndChoice.options(for: fast(), now: now, firstMeal: ("Poha", meal))
        #expect(opts.map(\.kind) == [.firstMeal, .goal, .now])
        #expect(opts[0].date == meal && opts[0].detail == "Poha")
        #expect(opts[1].date == start.addingTimeInterval(16 * 3600))
    }

    @Test func dropsTheGoalWhenTheMealSitsOnItAndIgnoresPreFastFood() {
        let now = start.addingTimeInterval(26 * 3600)
        let onGoal = FastingEndChoice.options(for: fast(), now: now, firstMeal: ("Idli", start.addingTimeInterval(16 * 3600 + 120)))
        #expect(onGoal.map(\.kind) == [.firstMeal, .now])
        let before = FastingEndChoice.options(for: fast(), now: now, firstMeal: ("Dinner", start.addingTimeInterval(-600)))
        #expect(before.map(\.kind) == [.goal, .now])
    }

    @Test @MainActor func findsTheFirstRealMealAfterTheStartInTheDiary() throws {
        let db = try AppDatabase.empty()
        let iso = ISO8601DateFormatter()
        let begin = Date().addingTimeInterval(-20 * 3600)
        var meal = MealLog(date: DateFormatters.todayString, mealType: "breakfast")
        try db.saveMealLog(&meal)
        func log(_ name: String, _ kcal: Double, _ at: Date) throws {
            var e = FoodEntry(mealLogId: meal.id ?? 0, foodName: name, servingSizeG: 100, servings: 1,
                              calories: kcal, loggedAt: iso.string(from: at), date: DateFormatters.todayString)
            try db.saveFoodEntry(&e)
        }
        try log("Black coffee", 2, begin.addingTimeInterval(3 * 3600))      // fast-safe: not a meal
        try log("Poha", 250, begin.addingTimeInterval(17 * 3600))
        try log("Dal rice", 520, begin.addingTimeInterval(19 * 3600))
        let first = FastingEndChoice.firstMeal(after: begin, db: db)
        #expect(first?.name == "Poha")
    }
}
