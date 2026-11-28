import XCTest
@testable import DriftCore

/// Tier-0: deterministic regressions from the 2026-11-27 deep coach run
/// (48 live turns on Nebius Kimi-K3 through DriftChatSim). Each case is a
/// turn that misrouted or mis-parsed WITHOUT the model being at fault.
final class DeepCoachRunRegressionTests: XCTestCase {

    /// "how much protein have I had today?" carried "had" and opened a food
    /// search for the whole sentence.
    @MainActor
    func testIntakeQuestionIsNotRuledAsFoodLog() {
        if ToolRegistry.shared.allTools().isEmpty { ToolRegistration.registerAll() }
        for q in ["how much protein have i had today?", "what did i eat for lunch?",
                  "how many calories have i had today"] {
            let call = ToolRanker.tryRulePick(query: q, screen: .dashboard)
            XCTAssertNotEqual(call?.tool, "log_food", "'\(q)' must not be ruled a food log")
        }
        XCTAssertEqual(ToolRanker.tryRulePick(query: "i had 2 eggs", screen: .food)?.tool, "log_food",
                       "a real log must still rule-pick")
    }

    @MainActor
    func testStartWorkoutDropsLeadingArticle() {
        if ToolRegistry.shared.allTools().isEmpty { ToolRegistration.registerAll() }
        guard let schema = ToolRegistry.shared.allTools().first(where: { $0.name == "start_workout" }) else {
            return XCTFail("start_workout not registered")
        }
        XCTAssertEqual(ToolRanker.extractParamsForTool(schema, from: "start a push day workout")["name"], "push day")
        XCTAssertEqual(ToolRanker.extractParamsForTool(schema, from: "start my leg workout")["name"], "leg")
    }

    /// "I'm craving something sweet, what's a good option under 200 calories?"
    /// opened a 200-cal manual entry named after the sentence.
    @MainActor
    func testCalorieBudgetQuestionIsNotQuickAdd() {
        let q = "I'm craving something sweet, what's a good option under 200 calories?"
        if case .uiAction(.openManualFoodEntry, _) = StaticOverrides.match(q) {
            XCTFail("a calorie budget question must not open a quick-add entry")
        }
        guard case .uiAction(.openManualFoodEntry(_, let cal, _, _, _), _) = StaticOverrides.match("log chipotle bowl 800 calories") else {
            return XCTFail("a real quick-add must still work")
        }
        XCTAssertEqual(cal, 800)
    }

    /// "add magnesium 400mg to my supplements" created "Magnesium 400Mg To Mys".
    func testAddSupplementDropsDestinationPhrase() {
        XCTAssertEqual(StaticOverrides.parseAddSupplement("add magnesium 400mg to my supplements")?.name, "magnesium")
        XCTAssertEqual(StaticOverrides.parseAddSupplement("add magnesium 400mg to my supplements")?.dosage, "400mg")
        XCTAssertEqual(StaticOverrides.parseAddSupplement("add vitamin d to my stack")?.name, "vitamin d")
        XCTAssertEqual(StaticOverrides.parseAddSupplement("add creatine 5g")?.name, "creatine")
    }

    /// The model echoed its `<recent_entries>` context into the reply.
    func testEchoedContextBlockIsStripped() {
        let raw = "<recent_entries>\n48|lunch|Roti|297cal|0m\n</recent_entries>Lunch today: 3 rotis — about 750 calories."
        guard case .text(let text) = IntentClassifier.mapResponse(raw) else { return XCTFail("expected text") }
        XCTAssertEqual(text, "Lunch today: 3 rotis — about 750 calories.")
    }

    func testInstructionNarrationLeadInIsStripped() {
        let raw = "Here’s a warm, natural rewrite that meets all constraints:  You need at least 7 days of weight data."
        XCTAssertEqual(AIResponseCleaner.clean(raw), "You need at least 7 days of weight data.")
        let real = "Here's a quick 20-minute full-body blast. Do each move for 40 seconds."
        XCTAssertTrue(AIResponseCleaner.clean(real).hasPrefix("Here's a quick"), "a real answer must survive")
    }

    /// A user back after 60+ days was told "No weight data yet".
    func testStaleTrendStillReportsLastWeighIn() {
        let last = WeightEntry(date: "2026-08-20", weightKg: 82, source: "manual")
        let msg = WeightServiceAPI.staleTrendMessage(last: last, unit: .kg)
        XCTAssertTrue(msg.contains("82.0"), msg)
        XCTAssertTrue(msg.contains("2026-08-20"), msg)
        XCTAssertFalse(msg.contains("No weight data yet"), msg)
    }
}
