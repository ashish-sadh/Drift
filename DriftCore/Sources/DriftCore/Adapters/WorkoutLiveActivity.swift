import Foundation

/// What the lock-screen / Dynamic Island workout Live Activity shows. Built in
/// DriftCore so the shared workout UI can drive it on every platform; only iOS
/// registers a presenter (`DriftPlatform.workoutActivity`), elsewhere it's a
/// no-op.
public struct WorkoutLiveActivityState: Sendable, Equatable {
    public var workoutName: String
    /// Rebased start — elapsed trained time is `now − startTime`, exactly like
    /// the in-app clock, so the lock screen and the sheet always agree.
    public var startTime: Date
    /// End of the running rest countdown; nil when not resting.
    public var restEnd: Date?
    /// Non-nil while the workout is minimized: the frozen trained time. Drift
    /// excludes away-time from the workout clock, so a ticking lock-screen
    /// timer would jump backward on resume.
    public var pausedElapsed: TimeInterval?

    public var isPaused: Bool { pausedElapsed != nil }

    /// A workout on screen (or with the phone locked mid-workout). A rest that
    /// already ran out is dropped rather than shown as 0:00.
    public static func live(workoutName: String, startTime: Date, restEnd: Date?,
                            now: Date = Date()) -> Self {
        .init(workoutName: workoutName, startTime: startTime,
              restEnd: restEnd.flatMap { $0 > now ? $0 : nil }, pausedElapsed: nil)
    }

    /// A minimized workout: frozen clock, no rest countdown.
    public static func paused(workoutName: String, trainedSeconds: TimeInterval,
                              now: Date = Date()) -> Self {
        .init(workoutName: workoutName, startTime: now.addingTimeInterval(-trainedSeconds),
              restEnd: nil, pausedElapsed: max(0, trainedSeconds))
    }
}

/// iOS: ActivityKit-backed. One activity at a time; `show` starts or updates
/// it, `end` removes it (finish, discard, or no session left).
public protocol WorkoutLiveActivityPresenting: Sendable {
    @MainActor func show(_ state: WorkoutLiveActivityState)
    @MainActor func end()
}
