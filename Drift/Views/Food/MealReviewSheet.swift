import SwiftUI
import DriftCore

/// Standalone, presentable wrapper around the Photo Log review screen so ANY
/// source — text/voice food logging, "log my usual lunch" — can reuse the SAME
/// editable meal sheet that Snap uses: review items, tweak amount/macros, drop
/// what you didn't have, then log. Seeds `PhotoLogReviewView` with plain
/// `PhotoLogItem`s (no photo). #food-logging-reuse
struct MealReviewSheet: View {
    @State private var items: [PhotoLogEditableItem]
    private let confidence: Confidence
    private let notes: String?
    private let foodLog: FoodLogViewModel
    private let onLogged: () -> Void
    /// What the user typed/said — enables the "Fix it with AI" conversation.
    private let originalDescription: String?
    /// Meal slot the caller already knows ("…for dinner").
    private let initialMealType: MealType?

    init(items: [PhotoLogItem],
         confidence: Confidence = .medium,
         notes: String? = nil,
         originalDescription: String? = nil,
         initialMealType: MealType? = nil,
         foodLog: FoodLogViewModel,
         onLogged: @escaping () -> Void) {
        self.originalDescription = originalDescription
        self.initialMealType = initialMealType
        _items = State(initialValue: items.map { PhotoLogEditableItem(from: $0) })
        self.confidence = confidence
        self.notes = notes
        self.foodLog = foodLog
        self.onLogged = onLogged
    }

    var body: some View {
        PhotoLogReviewView(
            items: $items,
            overallConfidence: confidence,
            notes: notes,
            photo: nil,            // no photo: per-item AI-correction row hides itself
            foodLog: foodLog,
            onLogged: onLogged,
            onRetake: {},          // nothing to retake on a text/voice meal
            originalDescription: originalDescription,
            initialMealType: initialMealType
        )
    }
}
