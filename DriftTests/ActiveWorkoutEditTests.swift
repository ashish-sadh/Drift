import Testing
import Foundation
import DriftCore
@testable import Drift

/// Tier 1 — editing a saved workout (operator 2026-12-06): saved set rows
/// reopen in the workout screen in logged order, every set checked off, timed
/// exercises as timers.
struct ActiveWorkoutEditTests {

    @Test @MainActor func savedSetsReopenInOrderAllCheckedOff() {
        let rows = [
            WorkoutSet(workoutId: 1, exerciseName: "Squat", setOrder: 2, weightLbs: 185, reps: 5, isWarmup: false, exerciseOrder: 1),
            WorkoutSet(workoutId: 1, exerciseName: "Bench", setOrder: 1, weightLbs: 135, reps: 8, isWarmup: true, exerciseOrder: 0),
            WorkoutSet(workoutId: 1, exerciseName: "Squat", setOrder: 1, weightLbs: 185, reps: 6, isWarmup: false, exerciseOrder: 1),
            WorkoutSet(workoutId: 1, exerciseName: "Plank", setOrder: 1, weightLbs: nil, reps: nil, isWarmup: false, durationSec: 60, exerciseOrder: 2),
        ]
        let ex = ActiveWorkoutView.editorExercises(from: rows)
        #expect(ex.map(\.name) == ["Bench", "Squat", "Plank"])
        #expect(ex[1].sets.map(\.reps) == ["6", "5"], "sets in their logged order")
        #expect(ex.allSatisfy { $0.sets.allSatisfy(\.done) })
        #expect(ex[0].sets[0].isWarmup)
        #expect(ex[2].trackByTime && ex[2].sets[0].reps == "60", "a timed set reopens as its seconds")
        #expect(ex[2].sets[0].weight.isEmpty)
    }
}
