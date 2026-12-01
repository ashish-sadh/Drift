import Foundation

/// Parses a free-text / spoken meal description into structured food items
/// using the SAME cloud model that powers Drift Coach (Nebius when
/// provisioned). Feeds the editable review surface so text + voice logging
/// reuse the Snap review shape (`PhotoLogResponse`). Returns nil when the
/// model is unreachable or answers with nothing decodable — the caller then
/// degrades to the offline parser (`AIActionExecutor.parseMultiItemMeal`).
/// A decoded response with zero items is NOT nil; see `decode`.
/// #food-logging-reuse
///
/// In DriftCore (moved from the iOS app's `MealTextLogger`, #1101) so
/// Android's Describe flow logs meals through the same cloud brain with the
/// same prompt — mirroring `NebiusExerciseLogger`, the workout-side twin.
@MainActor
public enum NebiusMealLogger {

    /// Instruct the model to return ONLY the PhotoLogResponse JSON shape (same
    /// keys the photo path decodes) so we can `Codable`-decode the reply.
    static let systemPrompt = """
    You convert a meal description into structured nutrition data.
    Return ONLY a JSON object — no prose, no markdown fences — in exactly this shape:
    {"items":[{"name":"string","grams":number,"calories":number,"protein_g":number,"carbs_g":number,"fat_g":number,"fiber_g":number,"serving_unit":"g|piece|slice|cup|bowl|tbsp|plate","serving_amount":number,"confidence":"high|medium|low"}],"overall_confidence":"high|medium|low","notes":null}
    Rules:
    - One entry per distinct food. If a quantity is stated ("2 rotis", "a bowl of dal"), reflect it in grams + serving_amount.
    - Estimate macros for the described portion. Indian food is the default cuisine — assume typical home-cooked portions.
    - Never invent foods that weren't mentioned. If the text names no food, return {"items":[],"overall_confidence":"low","notes":null}.
    """

    /// Parse `text` via the coach cloud model. Returns nil only when the cloud
    /// is unconfigured, unreachable, or answers with nothing decodable, so the
    /// caller can fall back. A non-nil response with empty `items` means the
    /// model explicitly found no food — a different situation, and the
    /// caller's to handle.
    public static func parse(_ text: String) async -> PhotoLogResponse? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        // Cloud only when a key is provisioned and the toggle is on (off in
        // unit tests → offline path).
        guard CoachCloud.isConfigured, Preferences.coachCloudFoodParseEnabled else { return nil }
        CoachCloud.install()

        // Extraction budgets + one transient retry (CloudExtractionPolicy):
        // chat's 512 tokens truncates a many-item meal (a 12-item thali is the
        // notebook-page bug in food form), default temperature estimates
        // different macros for the same text run-to-run.
        return await CloudExtractionPolicy.withRetry {
            let raw = await LocalAIService.shared.respondDirect(
                systemPrompt: systemPrompt, message: trimmed,
                maxTokens: CloudExtractionPolicy.textMaxTokens,
                temperature: CloudExtractionPolicy.temperature)
            return decode(raw)
        }
    }

    // MARK: - Correction conversation

    /// Re-work the WHOLE meal from a plain-language correction — "it was 3
    /// rotis", "dal was a small bowl", "add raita", "no ghee". Multi-turn: the
    /// model sees the original description, the list as it stands now (incl.
    /// any hand edits), every earlier correction, and the new one, and returns
    /// the complete corrected list. Same JSON shape + decoder as `parse`.
    /// nil = cloud unavailable / nothing decodable (caller keeps the list).
    /// Field 2026-11-30: "Log with AI needs a correction conversation".
    public static func refine(original: String, current: [PhotoLogItem],
                              previousCorrections: [String],
                              correction: String) async -> PhotoLogResponse? {
        let fix = correction.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !fix.isEmpty else { return nil }
        guard CoachCloud.isConfigured, Preferences.coachCloudFoodParseEnabled else { return nil }
        CoachCloud.install()
        let message = refineMessage(original: original, current: current,
                                    previousCorrections: previousCorrections, correction: fix)
        return await CloudExtractionPolicy.withRetry {
            let raw = await LocalAIService.shared.respondDirect(
                systemPrompt: refineSystemPrompt, message: message,
                maxTokens: CloudExtractionPolicy.textMaxTokens,
                temperature: CloudExtractionPolicy.temperature)
            return decode(raw)
        }
    }

    static let refineSystemPrompt = systemPrompt + """

    You are CORRECTING an existing meal log. Apply the user's correction to the current list and return the COMPLETE updated list (every item, changed or not) in the same JSON shape.
    - Change only what the correction asks for; keep every other item exactly as given (same name, grams and macros).
    - A count change ("it was 3 rotis") rescales that item's grams and macros to the new count.
    - A size word ("small bowl", "half", "a big plate") resizes that item's portion and macros.
    - "add X" appends an item; "no X" / "remove X" / "didn't have X" drops it; "X instead of Y" replaces Y.
    - A cooking/ingredient change ("with ghee", "no oil", "made with milk") re-estimates that item's macros.
    """

    /// Pure: the user message for a refine turn. Tier-0 tested — the model
    /// must see the original text, the CURRENT list (with the user's hand
    /// edits, not the first parse), the correction history and the new ask.
    nonisolated static func refineMessage(original: String, current: [PhotoLogItem],
                                          previousCorrections: [String],
                                          correction: String) -> String {
        let rows = current.map { i -> String in
            let amount = i.servingAmount.map { a in " \(fmt(a)) \(i.servingUnit ?? "serving")," } ?? ""
            return "- \(i.name):\(amount) \(fmt(i.grams))g, \(fmt(i.calories)) kcal, P \(fmt(i.proteinG))g, C \(fmt(i.carbsG))g, F \(fmt(i.fatG))g, fiber \(fmt(i.fiberG))g"
        }.joined(separator: "\n")
        var out = "Original description: \(original)\n\nCurrent list:\n\(rows.isEmpty ? "(empty)" : rows)"
        if !previousCorrections.isEmpty {
            out += "\n\nEarlier corrections (already applied):\n"
                + previousCorrections.map { "- \($0)" }.joined(separator: "\n")
        }
        out += "\n\nNew correction: \(correction)\n\nReturn the complete corrected list."
        return out
    }

    nonisolated private static func fmt(_ v: Double) -> String {
        v == v.rounded() ? String(Int(v)) : String(format: "%.1f", v)
    }

    /// Extract + decode the first top-level JSON object from the model's reply.
    /// Pure (no I/O) so it's unit-testable.
    ///
    /// nil means **no decodable object** — dead transport, a truncated body, or
    /// the model answering in prose. A response with ZERO items is a valid
    /// decode: it is the model saying, exactly as the prompt instructs, "there
    /// is no food here." Emptiness is the caller's question, not the decoder's
    /// — Snap shows its no-food copy, Describe and Voice fall through to the
    /// offline parser. #1195: folding empty into nil made Snap's empty branch
    /// dead code, so a foodless photo was reported as a network failure.
    nonisolated public static func decode(_ raw: String) -> PhotoLogResponse? {
        guard let json = CloudExtractionPolicy.extractJSONObject(raw),
              let data = json.data(using: .utf8),
              let resp = try? JSONDecoder().decode(PhotoLogResponse.self, from: data)
        else { return nil }
        return resp
    }
}
