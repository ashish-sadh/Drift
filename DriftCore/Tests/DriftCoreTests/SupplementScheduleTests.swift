import Foundation
import Testing
@testable import DriftCore

/// Tier-0: supplement schedules (daily / some weekdays / every N days) —
/// storage round-trip, "is it due on this day", and the display label.
struct SupplementScheduleTests {
    let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        c.locale = Locale(identifier: "en_US")
        return c
    }()

    func day(_ y: Int, _ m: Int, _ d: Int, hour: Int = 10) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: hour))!
    }

    @Test func nilAndJunkMeanDaily_soExistingRowsKeepTheirMeaning() {
        #expect(SupplementSchedule(raw: nil) == .daily)
        #expect(SupplementSchedule(raw: "") == .daily)
        #expect(SupplementSchedule(raw: "weird") == .daily)
        #expect(SupplementSchedule(raw: "days:") == .daily)
        #expect(SupplementSchedule(raw: "days:1,2,3,4,5,6,7") == .daily, "all seven days IS daily")
        #expect(SupplementSchedule(raw: "every:1:2026-12-01") == .daily)
        #expect(SupplementSchedule.daily.raw == nil)
    }

    @Test func roundTripsThroughStorage() {
        let cases: [SupplementSchedule] = [.days([1]), .days([2, 4, 6]), .everyNDays(2, anchor: "2026-12-02")]
        for s in cases { #expect(SupplementSchedule(raw: s.raw) == s) }
    }

    @Test func weekdaysAreDueOnlyOnThoseDays() {
        // 2026-12-06 is a Sunday (weekday 1).
        let weekly = SupplementSchedule.days([1])
        #expect(weekly.isDue(on: day(2026, 12, 6), calendar: cal))
        #expect(!weekly.isDue(on: day(2026, 12, 7), calendar: cal))
        #expect(weekly.isDue(on: day(2026, 12, 13), calendar: cal))
    }

    @Test func everyOtherDayAlternatesFromTheAnchor_bothDirections() {
        let alt = SupplementSchedule.everyNDays(2, anchor: "2026-12-02")
        #expect(alt.isDue(on: day(2026, 12, 2), calendar: cal))
        #expect(!alt.isDue(on: day(2026, 12, 3), calendar: cal))
        #expect(alt.isDue(on: day(2026, 12, 4, hour: 23), calendar: cal))
        #expect(!alt.isDue(on: day(2026, 12, 1), calendar: cal), "a day before the anchor is an off day")
        #expect(alt.isDue(on: day(2026, 11, 30), calendar: cal))
    }

    @Test func labelsReadLikeAPerson() {
        #expect(SupplementSchedule.daily.label(calendar: cal) == "Daily")
        #expect(SupplementSchedule.everyNDays(2, anchor: "2026-12-02").label(calendar: cal) == "Every other day")
        #expect(SupplementSchedule.everyNDays(3, anchor: "2026-12-02").label(calendar: cal) == "Every 3 days")
        #expect(SupplementSchedule.days([1]).label(calendar: cal) == "Weekly · Sun")
        #expect(SupplementSchedule.days([2, 3, 4, 5, 6]).label(calendar: cal) == "Weekdays")
        #expect(SupplementSchedule.days([1, 2, 4]).label(calendar: cal) == "Mon, Wed, Sun")
    }

    @Test func weeklyPresetStartsOnTheDayItsAdded() {
        let d3 = SupplementPreset.common.first { $0.name == "Vitamin D3 60K" }!
        #expect(d3.schedule(startingOn: day(2026, 12, 2), calendar: cal) == .days([4]))   // a Wednesday
        let creatine = SupplementPreset.common.first { $0.name == "Creatine" }!
        #expect(creatine.schedule(startingOn: day(2026, 12, 2), calendar: cal) == .daily)
        #expect(Set(SupplementPreset.common.map(\.name)).count == SupplementPreset.common.count, "no duplicate presets")
    }

    @Test func supplementWithoutScheduleIsDueEveryDay() {
        let s = Supplement(name: "Creatine")
        #expect(s.isDue(on: day(2026, 12, 3), calendar: cal))
    }
}
