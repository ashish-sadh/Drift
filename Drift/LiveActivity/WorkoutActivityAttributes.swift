import ActivityKit
import Foundation

/// Live Activity payload for an in-progress workout. Compiled into BOTH the app
/// (which starts/updates it) and the DriftWidget extension (which renders it) —
/// the two copies must stay identical, so this file is listed in both targets
/// in project.yml rather than duplicated.
struct WorkoutActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var workoutName: String
        /// Rebased start: elapsed = now − startTime (matches the in-app clock).
        var startTime: Date
        /// Running rest countdown end; nil when not resting.
        var restEnd: Date?
        /// Frozen trained seconds while minimized; nil = clock running.
        var pausedElapsed: Double?
    }
}
