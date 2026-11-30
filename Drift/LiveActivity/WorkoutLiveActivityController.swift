import ActivityKit
import Foundation
import DriftCore

/// ActivityKit presenter behind `DriftPlatform.workoutActivity`. Keeps at most
/// one workout activity alive; adopts one left over from a previous launch (or
/// gone stale after a rest ran out) so it's updated instead of stacked.
@MainActor
final class WorkoutLiveActivityController: WorkoutLiveActivityPresenting {
    private var lastState: WorkoutLiveActivityState?

    func show(_ state: WorkoutLiveActivityState) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        guard state != lastState else { return }   // re-renders call this freely
        lastState = state
        let content = ActivityContent(
            state: WorkoutActivityAttributes.ContentState(
                workoutName: state.workoutName, startTime: state.startTime,
                restEnd: state.restEnd, pausedElapsed: state.pausedElapsed),
            // Stale once the rest is over (if the app was backgrounded and
            // couldn't push an update) — the view then says "Rest over".
            staleDate: state.restEnd)
        let all = Activity<WorkoutActivityAttributes>.activities
        let plan = Self.plan(activities: all.map { ($0.id, Self.isReusable($0.activityState)) })
        // Close every extra — at most ONE workout activity on the lock screen.
        // Field 2026-11-29: two identical "P5 Day 2" cards stacked, because a
        // rest that ran out marked the activity STALE and the old check
        // (activityState == .active) requested a fresh one beside it.
        if !plan.end.isEmpty {
            let doomed = Set(plan.end)
            Task.detached {
                for a in Activity<WorkoutActivityAttributes>.activities where doomed.contains(a.id) {
                    await a.end(nil, dismissalPolicy: .immediate)
                }
            }
        }
        if let keep = plan.keep {
            // Updating a stale activity un-stales it. `Activity` isn't
            // Sendable — hand the task its id, not the object.
            Task.detached {
                await Activity<WorkoutActivityAttributes>.activities
                    .first { $0.id == keep }?.update(content)
            }
            return
        }
        do {
            _ = try Activity.request(attributes: WorkoutActivityAttributes(),
                                            content: content, pushType: nil)
        } catch {
            Log.app.error("Workout Live Activity request failed: \(error.localizedDescription)")
        }
    }

    /// Active AND stale activities are still on screen and can be updated;
    /// only ended / dismissed ones can't.
    nonisolated static func isReusable(_ state: ActivityState) -> Bool {
        switch state {
        case .active, .stale: return true
        default: return false
        }
    }

    /// Pure: which activity to keep updating (the first reusable one) and
    /// which to end (every other reusable one).
    nonisolated static func plan(activities: [(id: String, reusable: Bool)]) -> (keep: String?, end: [String]) {
        let reusable = activities.filter(\.reusable).map(\.id)
        return (reusable.first, Array(reusable.dropFirst()))
    }

    func end() {
        lastState = nil
        Task.detached {
            for a in Activity<WorkoutActivityAttributes>.activities {
                await a.end(nil, dismissalPolicy: .immediate)
            }
        }
    }
}
