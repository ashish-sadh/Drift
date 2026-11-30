import Testing
import Foundation
import ActivityKit
@testable import Drift

/// Tier 1 — rest-timer anchor identity (field report 2026-07-16: "timer
/// randomly starts on different exercises"). The bar used to be anchored by
/// ARRAY INDICES; deleting/adding a row above the resting set shifted every
/// index and the running countdown jumped to whichever row inherited it.
/// These pin the ID-anchored replacement across each mutation that shifts
/// indices.
struct ActiveWorkoutRestTimerTests {

    private func makeExercise(_ name: String, sets: Int = 3) -> ActiveWorkoutView.ActiveExercise {
        .init(name: name, sets: (0..<sets).map { _ in .init(weight: "135", reps: "8") },
              previousSets: [])
    }

    @Test func anchorSurvivesDeletingAnEarlierExercise() {
        // Rest running on Squat set 2; user removes Bench (above it).
        var exercises = [makeExercise("Bench Press"), makeExercise("Squat")]
        let anchorEx = exercises[1].id
        let anchorSet = exercises[1].sets[1].id

        exercises.remove(at: 0)   // index of Squat shifts 1 → 0

        // ID anchor still resolves to the same, correct row…
        #expect(ActiveWorkoutView.restAnchorAlive(exercises: exercises,
                                                  exerciseID: anchorEx, setID: anchorSet))
        // …whereas the old integer anchor (exerciseIndex 1) now points at
        // nothing / the wrong row — the reported bug.
        #expect(exercises.count == 1 && exercises[0].id == anchorEx)
    }

    @Test func anchorSurvivesAddingAndAutoAddedSets() {
        // Adding an exercise (chat strip) and the auto-added next set must
        // not move the bar.
        var exercises = [makeExercise("Squat")]
        let anchorEx = exercises[0].id
        let anchorSet = exercises[0].sets[0].id

        exercises.insert(makeExercise("Face Pull"), at: 0)   // chat "add face pulls"
        exercises[1].sets.append(.init(weight: "135", reps: "8"))  // auto-add

        #expect(ActiveWorkoutView.restAnchorAlive(exercises: exercises,
                                                  exerciseID: anchorEx, setID: anchorSet))
    }

    @Test func anchorDiesWithItsSet() {
        var exercises = [makeExercise("Squat")]
        let anchorEx = exercises[0].id
        let anchorSet = exercises[0].sets[1].id

        exercises[0].sets.removeAll { $0.id == anchorSet }

        #expect(!ActiveWorkoutView.restAnchorAlive(exercises: exercises,
                                                   exerciseID: anchorEx, setID: anchorSet),
                "a countdown for a deleted set must be stopped, not left running invisibly")
        // Deleting a DIFFERENT set leaves the anchor alive.
        var ex2 = [makeExercise("Bench Press")]
        let aEx = ex2[0].id, aSet = ex2[0].sets[0].id
        let victim = ex2[0].sets[2].id
        ex2[0].sets.removeAll { $0.id == victim }
        #expect(ActiveWorkoutView.restAnchorAlive(exercises: ex2, exerciseID: aEx, setID: aSet))
    }

    @Test func anchorDiesWithItsExercise() {
        var exercises = [makeExercise("Bench Press"), makeExercise("Squat")]
        let anchorEx = exercises[1].id
        let anchorSet = exercises[1].sets[0].id

        exercises.removeAll { $0.id == anchorEx }   // card menu / chat "drop squat"

        #expect(!ActiveWorkoutView.restAnchorAlive(exercises: exercises,
                                                   exerciseID: anchorEx, setID: anchorSet))
    }

    @Test func nilAnchorIsNeverAlive() {
        let exercises = [makeExercise("Squat")]
        #expect(!ActiveWorkoutView.restAnchorAlive(exercises: exercises, exerciseID: nil, setID: nil))
        #expect(!ActiveWorkoutView.restAnchorAlive(exercises: [], exerciseID: UUID(), setID: UUID()))
    }
}

// MARK: - Swipe-down minimize persistence

/// Field report 2026-11-27: "start workout → swipe the sheet down" made the
/// timer and the resume pill vanish, because dismiss only persisted once an
/// exercise existed. Swipe-down must behave like the Minimize button.
@Test func swipeDownPersistsALiveWorkoutEvenBeforeTheFirstExercise() {
    #expect(ActiveWorkoutView.shouldPersistOnDismiss(workoutEnded: false, isLive: true, hasExercises: false))
    #expect(ActiveWorkoutView.shouldPersistOnDismiss(workoutEnded: false, isLive: true, hasExercises: true))
}

@Test func finishedOrBackdatedEmptyWorkoutsAreNotPersistedOnDismiss() {
    #expect(!ActiveWorkoutView.shouldPersistOnDismiss(workoutEnded: true, isLive: true, hasExercises: true))
    #expect(!ActiveWorkoutView.shouldPersistOnDismiss(workoutEnded: false, isLive: false, hasExercises: false))
    #expect(ActiveWorkoutView.shouldPersistOnDismiss(workoutEnded: false, isLive: false, hasExercises: true))
}

// MARK: - Live Activity de-duplication (field 2026-11-29)

/// Two identical workout cards stacked on the lock screen: a rest that ran out
/// marked the activity stale, and the old code only reused ACTIVE ones.
@Test func liveActivityReusesAStaleActivityInsteadOfStacking() {
    #expect(WorkoutLiveActivityController.isReusable(.stale))
    #expect(WorkoutLiveActivityController.isReusable(.active))
    #expect(!WorkoutLiveActivityController.isReusable(.ended))
    #expect(!WorkoutLiveActivityController.isReusable(.dismissed))
}

@Test func liveActivityKeepsOneAndEndsTheExtras() {
    let plan = WorkoutLiveActivityController.plan(activities: [
        (id: "gone", reusable: false), (id: "a", reusable: true), (id: "b", reusable: true),
    ])
    #expect(plan.keep == "a")
    #expect(plan.end == ["b"])
    #expect(WorkoutLiveActivityController.plan(activities: []).keep == nil)
}
