import Foundation
import FoundationModels

/// Understands a sentence about a meal with Apple Intelligence's on-device model when it's available, else with
/// `MealParser`'s rules. The model only splits the sentence into foods and amounts: every number logged comes from
/// Tally's own food database.
enum MealUnderstanding {
    static var isModelAvailable: Bool {
        if case .available = SystemLanguageModel.default.availability { return true }
        return false
    }

    static func parse(_ text: String) async -> SpokenMeal {
        let rules = MealParser.parse(text)
        guard isModelAvailable else { return rules }
        do {
            let session = LanguageModelSession(instructions: instructions)
            let response = try await session.respond(to: text, generating: GeneratedMeal.self,
                                                     options: GenerationOptions(sampling: .greedy))
            let parsed = spokenMeal(response.content, said: text)
            // The rules know the meal from "for breakfast" reliably; the model may miss it.
            guard !parsed.items.isEmpty else { return rules }
            return SpokenMeal(groups: parsed.groups, meal: parsed.meal ?? rules.meal)
        } catch {
            return rules
        }
    }

    static let instructions = """
        You split what someone says they ate or drank into separate foods for a food diary. \
        List only foods and drinks they said, in the order said, never adding any. \
        Keep a dish's name whole ("mac and cheese", "peanut butter and jelly sandwich", "fish and chips"), \
        but split separate foods ("eggs and toast" is two foods; "toast with butter" is toast, then butter). \
        Leave amounts out of the name. Use the singular name ("egg", not "eggs").
        """

    /// The model's foods, kept only when a word of the name was actually said.
    static func spokenMeal(_ g: GeneratedMeal, said text: String) -> SpokenMeal {
        let said = Set(FoodSearch.tokens(text).map(FoodSearch.singular))
        let items: [SpokenItem] = g.items.compactMap { item in
            let name = item.name.trimmingCharacters(in: .whitespaces).lowercased()
            let words = FoodSearch.tokens(name).map(FoodSearch.singular)
            guard !words.isEmpty, !said.isDisjoint(with: words) else { return nil }
            let unit = item.unit.trimmingCharacters(in: .whitespaces).lowercased()
            return SpokenItem(name: name, quantity: item.quantity > 0 ? item.quantity : nil,
                              unit: unit.isEmpty ? nil : (MealParser.units[unit] ?? unit))
        }
        let meal = Meal(rawValue: g.meal.lowercased()) ?? (g.meal.lowercased() == "snack" ? .snacks : nil)
        return SpokenMeal(groups: items.map { [$0] }, meal: meal)
    }
}

@Generable
struct GeneratedMeal {
    @Guide(description: "breakfast, lunch, dinner or snacks when the person named the meal; otherwise an empty string")
    var meal: String
    @Guide(description: "Each food or drink they had, in the order said")
    var items: [GeneratedItem]
}

@Generable
struct GeneratedItem {
    @Guide(description: "The food's plain singular name without the amount, e.g. egg, toast, peanut butter, latte")
    var name: String
    @Guide(description: "How many: 2 for 'two eggs', 0.5 for 'half a bagel', 100 for '100 grams'. 0 when no amount was said")
    var quantity: Double
    @Guide(description: "The unit said, one of: cup, slice, piece, g, oz, ml, tbsp, tsp, scoop, bowl, glass, can, bottle, serving, large, medium, small. Empty when none")
    var unit: String
}
