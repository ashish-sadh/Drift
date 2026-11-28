import Foundation
import Testing
@testable import DriftCore

/// Tier 0 — the lock-screen workout clock (field request 2026-11-27: "should
/// also show on lock screen — timer, wait time").
struct WorkoutLiveActivityStateTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func liveKeepsARunningRest() {
        let end = now.addingTimeInterval(75)
        let s = WorkoutLiveActivityState.live(workoutName: "Push", startTime: now.addingTimeInterval(-600),
                                              restEnd: end, now: now)
        #expect(s.restEnd == end)
        #expect(!s.isPaused)
        #expect(s.startTime == now.addingTimeInterval(-600))
    }

    @Test func liveDropsARestThatAlreadyEnded() {
        let s = WorkoutLiveActivityState.live(workoutName: "Push", startTime: now,
                                              restEnd: now.addingTimeInterval(-1), now: now)
        #expect(s.restEnd == nil)
    }

    /// Minimized: the clock is frozen at trained time (away-time doesn't
    /// count), and there's no rest countdown.
    @Test func pausedFreezesTrainedTimeAndDropsRest() {
        let s = WorkoutLiveActivityState.paused(workoutName: "Legs", trainedSeconds: 1500, now: now)
        #expect(s.isPaused)
        #expect(s.pausedElapsed == 1500)
        #expect(s.restEnd == nil)
        #expect(s.startTime == now.addingTimeInterval(-1500))
    }

    @Test func pausedNeverShowsNegativeTime() {
        #expect(WorkoutLiveActivityState.paused(workoutName: "x", trainedSeconds: -5, now: now).pausedElapsed == 0)
    }
}
