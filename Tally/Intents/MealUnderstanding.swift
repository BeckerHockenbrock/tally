import Foundation
import FoundationModels
import os

/// Understands a sentence about a meal with Apple Intelligence's on-device model when it's available, else with
/// `MealParser`'s rules. The model only splits the sentence into foods and amounts: every number logged comes from
/// Tally's own food database.
enum MealUnderstanding {
    static var isModelAvailable: Bool {
        if case .available = SystemLanguageModel.default.availability { return true }
        return false
    }

    /// The model can take ten seconds to load the first time; past this, the rules answer.
    static let patience: Duration = .seconds(8)
    private static let log = Logger(subsystem: "com.tally", category: "understanding")
    /// Loaded ahead by `prewarm` for the next sentence.
    @MainActor private static var ready: LanguageModelSession?

    /// Loads the model before it's needed, when the coach opens.
    @MainActor static func prewarm() {
        guard isModelAvailable, ready == nil else { return }
        let session = LanguageModelSession(instructions: instructions)
        ready = session
        // Off the main thread, so opening the coach never waits for it.
        Task.detached(priority: .utility) { session.prewarm() }
    }

    @MainActor static func parse(_ text: String) async -> SpokenMeal {
        let rules = MealParser.parse(text)
        guard isModelAvailable else { return rules }
        // A new session each time, so one meal never colors the next.
        let session = ready ?? LanguageModelSession(instructions: instructions)
        ready = nil
        guard let generated = await generate(text, session) else {
            log.info("Used the rules")
            return rules
        }
        let parsed = spokenMeal(generated, said: text)
        guard !parsed.items.isEmpty else { return rules }
        log.info("Used the model")
        // The rules know the meal from "for breakfast" reliably; the model may miss it.
        return SpokenMeal(groups: withPlace(parsed.groups, from: rules),
                          meal: rules.meal ?? parsed.meal.flatMap { wasSaid($0, in: text) ? $0 : nil })
    }

    /// The model fills in a likely meal ("lunch" for a burrito bowl) when none was named; the time of day is better.
    static func wasSaid(_ meal: Meal, in text: String) -> Bool {
        let words = Set(FoodSearch.tokens(text).map(FoodSearch.singular))
        return switch meal {
        case .snacks: words.contains("snack")
        case .dinner: words.contains("dinner") || words.contains("supper")
        case .breakfast, .lunch: words.contains(meal.rawValue)
        }
    }

    /// The model's answer, or nil when it fails or runs out of `patience`.
    @MainActor private static func generate(_ text: String, _ session: LanguageModelSession) async -> GeneratedMeal? {
        let (answers, answer) = AsyncStream.makeStream(of: GeneratedMeal?.self)
        let start = ContinuousClock.now
        let work = Task {
            do {
                let response = try await session.respond(to: text, generating: GeneratedMeal.self,
                                                         options: GenerationOptions(sampling: .greedy))
                log.info("Model answered in \(start.duration(to: .now))")
                answer.yield(response.content)
            } catch {
                log.error("Model failed after \(start.duration(to: .now)): \(error)")
                answer.yield(nil)
            }
        }
        let timer = Task {
            try? await Task.sleep(for: patience)
            answer.yield(nil)
        }
        defer {
            work.cancel()
            timer.cancel()
            answer.finish()
        }
        for await first in answers { return first }
        return nil
    }

    /// The rules know "at Chipotle" reliably too: one place said for the whole meal fills in where the model left it out.
    static func withPlace(_ groups: [[SpokenItem]], from rules: SpokenMeal) -> [[SpokenItem]] {
        let places = Set(rules.items.map(\.place))
        guard places.count == 1, let place = places.first ?? nil else { return groups }
        return groups.map { $0.map { item in
            var item = item
            item.place = item.place ?? place
            return item
        } }
    }

    static let instructions = """
        You split what someone says they ate or drank into separate foods for a food diary. \
        List only foods and drinks they said, in the order said, never adding any. \
        Keep a dish's name whole ("mac and cheese", "pepperoni pizza", "fish and chips"), \
        but split separate foods ("eggs and toast" is two foods; "toast with butter" is toast, then butter). \
        Leave amounts and the restaurant out of the name, but keep a menu item's own name whole ("Big Mac"). \
        When they say where a food came from ("at Chipotle", "from Starbucks"), put that in its place. Use the singular name ("egg", not "eggs").
        """

    /// The model's foods, kept only when a word of the name was actually said.
    static func spokenMeal(_ g: GeneratedMeal, said text: String) -> SpokenMeal {
        let said = Set(FoodSearch.tokens(text).map(FoodSearch.singular))
        let items: [SpokenItem] = g.items.compactMap { item in
            let name = item.name.trimmingCharacters(in: .whitespaces).lowercased()
            let words = FoodSearch.tokens(name).map(FoodSearch.singular)
            guard !words.isEmpty, !said.isDisjoint(with: words) else { return nil }
            return SpokenItem(name: name, quantity: item.quantity > 0 ? item.quantity : nil,
                              unit: unit(item.unit, said: text),
                              place: place(item.place, said: said))
        }
        let meal = Meal(rawValue: g.meal.lowercased()) ?? (g.meal.lowercased() == "snack" ? .snacks : nil)
        return SpokenMeal(groups: items.map { [$0] }, meal: meal)
    }

    /// The model's unit, kept only when it was said: it makes up "tbsp" for guac, which would log the wrong amount.
    static func unit(_ name: String, said text: String) -> String? {
        func known(_ word: String) -> String? {
            MealParser.units[word] ?? (MenuLookup.sizes.contains(word) ? word : nil)
        }
        guard let unit = known(name.trimmingCharacters(in: .whitespaces).lowercased()) else { return nil }
        // "100g" is one word.
        let words = FoodSearch.tokens(text).map { String($0.drop(while: \.isNumber)) }
        return words.contains { known($0) == unit } ? unit : nil
    }

    /// The model's place, kept only when it was said. "Home" isn't a place to look a food up in.
    private static func place(_ name: String, said: Set<String>) -> SpokenPlace? {
        let words = FoodSearch.tokens(name).map(FoodSearch.singular)
        guard !words.isEmpty, words.allSatisfy(said.contains) else { return nil }
        return PlaceParser.segments(" at " + MealParser.normalize(name)).first?.place
    }
}

@Generable
struct GeneratedMeal: Sendable {
    @Guide(description: "breakfast, lunch, dinner or snacks when the person named the meal; otherwise an empty string")
    var meal: String
    @Guide(description: "Each food or drink they had, in the order said")
    var items: [GeneratedItem]
}

@Generable
struct GeneratedItem: Sendable {
    @Guide(description: "The food's plain singular name without the amount, e.g. egg, toast, peanut butter, latte")
    var name: String
    @Guide(description: "How many: 2 for 'two eggs', 0.5 for 'half a bagel', 100 for '100 grams'. 0 when no amount was said")
    var quantity: Double
    @Guide(description: "The unit said, one of: cup, slice, piece, g, oz, ml, tbsp, tsp, scoop, bowl, glass, can, bottle, serving, large, medium, small. Empty when none")
    var unit: String
    @Guide(description: "The restaurant, chain or store this food came from, as said, e.g. Chipotle. Empty when none was said")
    var place: String
}
