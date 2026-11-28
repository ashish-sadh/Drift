import ActivityKit
import Foundation
import DriftCore

/// ActivityKit presenter behind `DriftPlatform.workoutActivity`. Keeps at most
/// one workout activity alive; adopts one left over from a previous launch so
/// a relaunch updates it instead of stacking a second.
@MainActor
final class WorkoutLiveActivityController: WorkoutLiveActivityPresenting {
    private var activity: Activity<WorkoutActivityAttributes>?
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
        let existing = activity ?? Activity<WorkoutActivityAttributes>.activities.first
        if let existing, existing.activityState == .active {
            activity = existing
            // `Activity` isn't Sendable — hand the task its id, not the object.
            let id = existing.id
            Task.detached {
                await Activity<WorkoutActivityAttributes>.activities
                    .first { $0.id == id }?.update(content)
            }
            return
        }
        do {
            activity = try Activity.request(attributes: WorkoutActivityAttributes(),
                                            content: content, pushType: nil)
        } catch {
            Log.app.error("Workout Live Activity request failed: \(error.localizedDescription)")
        }
    }

    func end() {
        lastState = nil
        activity = nil
        Task.detached {
            for a in Activity<WorkoutActivityAttributes>.activities {
                await a.end(nil, dismissalPolicy: .immediate)
            }
        }
    }
}
