import AppIntents
import CoreSpotlight
import Foundation
import SwiftData

/// A food for Siri and Shortcuts. Its id is the food's source ID (`core:`, `branded:`, `custom:`, …), so it
/// opens from the food databases or from your own copy, like a diary entry does.
struct FoodEntity: AppEntity, IndexedEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Food", numericFormat: "\(placeholder: .int) foods")
    static let defaultQuery = FoodEntityQuery()

    let id: String
    @Property(title: "Name", indexingKey: \.displayName) var name: String
    var brand: String?
    /// "1 medium · 105 kcal", as Add Food lists it.
    var detail: String
    /// The numbers for one serving (the food's first portion, else 100 g), so Siri can answer
    /// "how much protein is in this" about a food on screen.
    /// "Apple, raw" is also found as "apple".
    @Property(title: "Everyday Name", indexingKey: \.alternateNames) var otherNames: [String]
    @Property(title: "Serving") var serving: String
    @Property(title: "Calories per Serving") var calories: Int
    @Property(title: "Protein per Serving (g)") var protein: Double
    @Property(title: "Carbs per Serving (g)") var carbs: Double
    @Property(title: "Fat per Serving (g)") var fat: Double

    init(_ summary: FoodSummary) {
        id = summary.sourceID
        brand = summary.brand
        detail = summary.subtitle
        name = summary.name
        otherNames = [SpokenFoods.everydayName(summary.name)]
        let portion = summary.defaultPortion ?? Portion(label: "100 g", grams: 100)
        let f = portion.grams / 100
        serving = portion.label
        calories = Int(Nutrition.labelKcal(summary.kcal * f))
        protein = (summary.protein * f * 10).rounded() / 10
        carbs = (summary.carbs * f * 10).rounded() / 10
        fat = (summary.fat * f * 10).rounded() / 10
    }

    /// Siri and Shortcuts can refer to the food Food Detail is showing ("log this to dinner").
    static func activity(_ activity: NSUserActivity, for summary: FoodSummary) {
        activity.title = summary.name
        activity.appEntityIdentifier = EntityIdentifier(for: FoodEntity.self, identifier: summary.sourceID)
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", subtitle: "\(detail)")
    }
}

struct FoodEntityQuery: EntityStringQuery {
    @MainActor
    func entities(for identifiers: [String]) async throws -> [FoodEntity] {
        let context = IntentEnvironment.actions().context
        var found: [FoodEntity] = []
        for id in identifiers {
            if let food = await FoodLibrary.detail(sourceID: id, context: context) { found.append(FoodEntity(food.summary)) }
        }
        return found
    }

    /// Your foods first, then the database, as Add Food searches. A clear match comes back alone so Siri logs it;
    /// otherwise the top three, for Siri to ask which one.
    @MainActor
    func entities(matching string: String) async throws -> [FoodEntity] {
        let actions = IntentEnvironment.actions()
        let results = await FoodLookup.search(string, context: actions.context, now: actions.now())
        return FoodLookup.pick(results, query: string).map(FoodEntity.init)
    }

    /// Favorites, then what you usually have at this meal.
    @MainActor
    func suggestedEntities() async throws -> [FoodEntity] {
        let actions = IntentEnvironment.actions()
        return FoodLookup.suggested(context: actions.context, meal: actions.currentMeal, now: actions.now())
            .map(FoodEntity.init)
    }
}

/// Finding a food from what someone said, without a screen.
@MainActor
enum FoodLookup {
    /// Spoken words in front of a food that aren't part of its name ("a banana", "my protein shake").
    static let fillerWords: Set<String> = ["a", "an", "some", "my", "the", "one", "of"]

    static func spokenQuery(_ text: String) -> String {
        var words = text.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        while words.count > 1, let first = words.first, fillerWords.contains(first) { words.removeFirst() }
        return words.joined(separator: " ")
    }

    /// Your foods and how much you use them; favorites count as foods you log all the time (as in Add Food).
    static func personal(context: ModelContext, now: Date) -> [FoodSearch.Personal] {
        let usage = FoodUsage.load(context, now: now)
        let saved = (try? context.fetch(FetchDescriptor<UserFood>())) ?? []
        return saved.map { FoodSearch.Personal(summary: $0.detail.summary, usage: $0.favorite ? 1 : usage.score($0.sourceID)) }
    }

    /// Search results with your matching foods first, as Add Food lists them.
    static func search(_ text: String, context: ModelContext, now: Date, limit: Int = 10) async -> [FoodSummary] {
        let q = spokenQuery(text)
        let words = FoodSearch.queryWords(q)
        guard !words.isEmpty else { return [] }
        let personal = personal(context: context, now: now)
        let results: [FoodSummary]
        if let db = FoodDatabase.shared {
            // Spoken words are whole words, so the last isn't a prefix (the trailing space says so).
            results = await db.search(q + " ", limit: limit, personal: personal)
        } else {
            results = personal
                .compactMap { p in
                    FoodSearch.personalMatchQuality(p.summary, queryWords: words, prefixLast: false)
                        .map { (p.summary, $0 + p.usage) }
                }
                .sorted { $0.1 > $1.1 }.prefix(limit)
                .map { var s = $0.0; s.personal = true; return s }
        }
        return results.filter(\.personal) + results.filter { !$0.personal }
    }

    /// One food when it's clearly the one meant, else up to three to choose from.
    static func pick(_ results: [FoodSummary], query: String) -> [FoodSummary] {
        guard let first = results.first else { return [] }
        return isClear(first, among: results, query: query) ? [first] : Array(results.prefix(3))
    }

    /// The top result is clear when it's the only one, it's named exactly what was said, or every word said is a
    /// whole word of its name and it's one of your foods or a verified food.
    static func isClear(_ top: FoodSummary, among results: [FoodSummary], query: String) -> Bool {
        if results.count == 1 { return true }
        let q = spokenQuery(query)
        if FoodSearch.nameKey(top.name) == FoodSearch.nameKey(q) { return true }
        // "Butter" when the top result is the peanut butter you log, but there's plain butter too: ask.
        func plain(_ food: FoodSummary) -> Bool {
            FoodSearch.nameKey(SpokenFoods.everydayName(food.name)) == FoodSearch.nameKey(q)
        }
        if top.personal, !plain(top), results.contains(where: plain) { return false }
        let words = FoodSearch.queryWords(q)
        let nameOnly = FoodSummary(id: 0, sourceID: "", name: top.name, brand: top.brand, kind: "", source: "",
                                   kcal: 0, protein: 0, carbs: 0, fat: 0, defaultPortion: nil)
        let whole = FoodSearch.personalMatchQuality(nameOnly, queryWords: words, prefixLast: false) == 1
        return whole && (top.personal || top.verified)
    }

    /// Favorites, then foods usually had at `meal`, then other recent foods. At most `limit`.
    static func suggested(context: ModelContext, meal: Meal, now: Date, limit: Int = 40) -> [FoodSummary] {
        let saved = (try? context.fetch(FetchDescriptor<UserFood>())) ?? []
        let byID = Dictionary(saved.map { ($0.sourceID, $0) }, uniquingKeysWith: { a, _ in a })
        let usage = FoodUsage.load(context, now: now)
        let favorites = saved.filter(\.favorite).sorted { $0.name < $1.name }.map(\.sourceID)
        let usual = usage.recents(for: meal).map(\.sourceID)
        let recent = usage.recents(excluding: Set(usual)).map(\.sourceID)
        var seen = Set<String>()
        return (favorites + usual + recent)
            .filter { seen.insert($0).inserted }
            .compactMap { byID[$0]?.detail.summary }
            .prefix(limit).map { $0 }
    }
}
