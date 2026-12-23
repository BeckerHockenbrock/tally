import Foundation
import FoundationModels

/// Understands a sentence about a meal, for Siri: with Apple Intelligence (`MealReading`, the same reader the Coach uses)
/// when it's available, else with `MealParser`'s rules. Every number logged comes from Tally, never from the model.
enum MealUnderstanding {
    static var isModelAvailable: Bool {
        if case .available = SystemLanguageModel.default.availability { return true }
        return false
    }

    /// The model can take ten seconds to load the first time; past this, the rules answer.
    static let patience: Duration = .seconds(8)

    @MainActor static func parse(_ text: String) async -> SpokenMeal {
        let rules = MealParser.parse(text)
        guard let reading = await MealReading.read(text, meal: [], patience: patience) else { return rules }
        let items = reading.applied(to: []).map { SpokenItem($0, was: nil) }
        // The rules know the meal from "for breakfast" reliably.
        return items.isEmpty ? rules : SpokenMeal(groups: items.map { [$0] }, meal: rules.meal)
    }
}
