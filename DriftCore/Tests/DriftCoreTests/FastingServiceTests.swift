import Foundation
import Testing
@testable import DriftCore

/// Tier 0 — fasting tracker (operator request 2026-11-29).
struct FastingServiceTests {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    func h(_ hours: Double) -> TimeInterval { hours * 3600 }

    @Test func startEndRoundTrip() throws {
        let db = try AppDatabase.empty()
        let s = try FastingService.start(targetMinutes: 16 * 60, at: t0, now: t0, db: db)
        #expect(s.isActive)
        #expect(try FastingService.current(db: db)?.id == s.id)

        let ended = try FastingService.end(at: t0.addingTimeInterval(h(16.5)), db: db)
        #expect(!ended.isActive)
        #expect(ended.reachedGoal())
        #expect(try FastingService.current(db: db) == nil)
        #expect(try FastingService.history(db: db).count == 1)
    }

    @Test func cannotStartTwoFasts() throws {
        let db = try AppDatabase.empty()
        try FastingService.start(targetMinutes: 960, at: t0, now: t0, db: db)
        #expect(throws: FastingError.alreadyFasting) {
            try FastingService.start(targetMinutes: 960, at: t0, now: t0, db: db)
        }
    }

    @Test func startCanBeBackdatedButNotInTheFuture() throws {
        let db = try AppDatabase.empty()
        #expect(throws: FastingError.startInFuture) {
            try FastingService.start(targetMinutes: 960, at: t0.addingTimeInterval(h(2)), now: t0, db: db)
        }
        let s = try FastingService.start(targetMinutes: 960, at: t0.addingTimeInterval(-h(3)), now: t0, db: db)
        #expect(abs(s.elapsed(now: t0) - h(3)) < 1)
        let moved = try FastingService.updateStart(to: t0.addingTimeInterval(-h(5)), now: t0, db: db)
        #expect(abs(moved.elapsed(now: t0) - h(5)) < 1)
    }

    @Test func endBeforeStartClampsToZero() throws {
        let db = try AppDatabase.empty()
        try FastingService.start(targetMinutes: 960, at: t0, now: t0, db: db)
        let ended = try FastingService.end(at: t0.addingTimeInterval(-60), db: db)
        #expect(ended.elapsed() == 0)
    }

    /// Discard touches ONLY the running fast — history is never deleted.
    @Test func discardOnlyRemovesTheActiveFast() throws {
        let db = try AppDatabase.empty()
        try FastingService.start(targetMinutes: 960, at: t0, now: t0, db: db)
        try FastingService.end(at: t0.addingTimeInterval(h(16)), db: db)
        try FastingService.start(targetMinutes: 960, at: t0.addingTimeInterval(h(24)),
                                 now: t0.addingTimeInterval(h(24)), db: db)
        try FastingService.discardActive(db: db)
        #expect(try FastingService.current(db: db) == nil)
        #expect(try FastingService.history(db: db).count == 1)
    }

    @Test func stagesProgressWithTime() {
        #expect(FastingStage.at(elapsed: 0).title == "Fed")
        #expect(FastingStage.at(elapsed: h(12.5)).title == "Fat-burning")
        #expect(FastingStage.at(elapsed: h(30)).title == "Autophagy")
        #expect(FastingStage.at(elapsed: h(100)).title == "Three days")
        #expect(FastingStage.next(after: h(12.5))?.startHour == 16)
        #expect(FastingStage.next(after: h(25))?.startHour == 36)
        #expect(FastingStage.next(after: h(73)) == nil)
    }

    @Test func plansNameTheEatingWindow() {
        #expect(FastingPlan(hours: 16).name == "16:8")
        #expect(FastingPlan(hours: 24).name == "24h")
        #expect(FastingPlan(hours: 48).name == "48h")
        #expect(FastingPlan(hours: 48).isExtended && !FastingPlan(hours: 24).isExtended)
        #expect(FastingPlan.presets.map(\.hours).contains(72))
    }

    /// Extended fasts get a reminder at each day-scale stage before the goal.
    @Test func remindersForA48HourFast() {
        let s = FastingSession(id: 9, startedAt: t0, targetMinutes: 48 * 60)
        let ids = FastingService.reminders(for: s, now: t0).map(\.id)
        #expect(ids.contains("drift.fast.9.h36"))
        #expect(!ids.contains("drift.fast.9.h48"))          // == goal, not doubled
        #expect(!ids.contains("drift.fast.9.h24"))          // == halfway (24h), folded in
        #expect(ids.last == "drift.fast.9.goal")
        #expect(FastingStage.at(elapsed: h(50)).title == "Two days")
    }

    @Test func remindersForA16HourFast() {
        let s = FastingSession(id: 7, startedAt: t0, targetMinutes: 960)
        let r = FastingService.reminders(for: s, now: t0)
        // halfway (8h), 12h stage, goal (16h). 16h stage == goal → not doubled.
        #expect(r.map(\.id) == ["drift.fast.7.half", "drift.fast.7.h12", "drift.fast.7.goal"])
        #expect(r.last?.fireAt == t0.addingTimeInterval(h(16)))
    }

    @Test func remindersOnlyInTheFutureAndNoneWhenEnded() {
        let s = FastingSession(id: 7, startedAt: t0, targetMinutes: 960)
        let later = FastingService.reminders(for: s, now: t0.addingTimeInterval(h(13)))
        #expect(later.map(\.id) == ["drift.fast.7.goal"])
        let ended = FastingSession(id: 7, startedAt: t0, targetMinutes: 960,
                                   endedAt: t0.addingTimeInterval(h(2)))
        #expect(FastingService.reminders(for: ended, now: t0).isEmpty)
    }

    /// 24h fast: halfway is 12h, so the 12h stage is folded into it.
    @Test func milestoneNearHalfwayIsNotDoubled() {
        let s = FastingSession(id: 1, startedAt: t0, targetMinutes: 24 * 60)
        let ids = FastingService.reminders(for: s, now: t0).map(\.id)
        #expect(!ids.contains("drift.fast.1.h12"))
        #expect(ids.contains("drift.fast.1.h16") && ids.contains("drift.fast.1.h18"))
    }

    @Test func statsAndStreak() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
        let today = cal.startOfDay(for: t0).addingTimeInterval(h(20))
        func fast(endingDaysAgo d: Double, hours: Double, target: Int = 16) -> FastingSession {
            let end = today.addingTimeInterval(-h(24 * d))
            return FastingSession(startedAt: end.addingTimeInterval(-h(hours)),
                                  targetMinutes: target * 60, endedAt: end)
        }
        let history = [fast(endingDaysAgo: 0, hours: 16), fast(endingDaysAgo: 1, hours: 17),
                       fast(endingDaysAgo: 2, hours: 12) /* missed goal */,
                       fast(endingDaysAgo: 3, hours: 18)]
        let st = FastingService.stats(for: history, now: today, calendar: cal)
        #expect(st.completedCount == 4)
        #expect(st.streakDays == 2)
        #expect(st.longestHours == 18)
        #expect(abs(st.averageHours - 15.75) < 0.01)
    }

    @Test func formatting() {
        #expect(FastingService.formatHours(h(16)) == "16h")
        #expect(FastingService.formatHours(h(16.5)) == "16h 30m")
        #expect(FastingService.formatHours(2700) == "45m")
        #expect(FastingService.clock(h(3) + 125) == "3:02:05")
    }

    @Test func coachContextLine() {
        let running = FastingSession(id: 1, startedAt: t0, targetMinutes: 960)
        let line = FastingService.contextLine(current: running, history: [], now: t0.addingTimeInterval(h(13)))
        #expect(line == "Fasting now: 13h in (Fat-burning stage), 3h to the 16h goal.")

        let done = FastingSession(startedAt: t0, targetMinutes: 960, endedAt: t0.addingTimeInterval(h(17)))
        let week = FastingService.contextLine(current: nil, history: [done], now: t0.addingTimeInterval(h(30)))
        #expect(week == "Fasting last 7 days: 1 fast, average 17h, 1 hit their goal. Not fasting right now.")

        #expect(FastingService.contextLine(current: nil, history: [], now: t0) == nil)
    }

    @Test func reminderIDsCoverEveryPlannedReminder() {
        for target in FastingPlan.presets.map(\.hours) {
            let s = FastingSession(id: 3, startedAt: t0, targetMinutes: target * 60)
            let planned = Set(FastingService.reminders(for: s, now: t0).map(\.id))
            #expect(planned.isSubset(of: Set(FastingReminderSync.allIDs(sessionID: 3))))
        }
    }

    /// Longer fasts (operator 2026-11-30) — but never past 7 days.
    @Test func targetIsCappedAtSevenDays() throws {
        let db = try AppDatabase.empty()
        let s = try FastingService.start(targetMinutes: 500 * 60, at: t0, now: t0, db: db)
        #expect(s.targetMinutes == 168 * 60)
        let changed = try FastingService.updateTarget(minutes: 96 * 60, db: db)
        #expect(changed.targetMinutes == 96 * 60)
        #expect(FastingPlan(hours: 96).isProlonged && !FastingPlan(hours: 72).isProlonged)
    }

    /// A 96h fast: halfway (48h) absorbs the 48h stage; 72h stage; goal.
    @Test func remindersForAFourDayFast() {
        let s = FastingSession(id: 4, startedAt: t0, targetMinutes: 96 * 60)
        let ids = FastingService.reminders(for: s, now: t0).map(\.id)
        #expect(ids.contains("drift.fast.4.half") && ids.contains("drift.fast.4.h72"))
        #expect(!ids.contains("drift.fast.4.h48"))
        #expect(ids.last == "drift.fast.4.goal")
    }

    @Test func everyStageHasABadge() {
        #expect(FastingStage.all.allSatisfy { !$0.emoji.isEmpty })
        #expect(FastingStage.all.contains { $0.title == "Autophagy" && $0.startHour == 24 })
    }

    @Test func goalStepperUsesHoursThenHalfDays() {
        #expect(FastingPlan.nextHours(from: 13, up: true) == 14)
        #expect(FastingPlan.nextHours(from: 24, up: true) == 36)
        #expect(FastingPlan.nextHours(from: 36, up: false) == 24)
        #expect(FastingPlan.nextHours(from: 24, up: false) == 23)
        #expect(FastingPlan.nextHours(from: 10, up: false) == 10)     // floor
        #expect(FastingPlan.nextHours(from: 168, up: true) == 168)    // ceiling
    }
}
