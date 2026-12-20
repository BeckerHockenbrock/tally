import AppIntents
import CoreSpotlight
import Foundation
import SwiftData

/// A saved meal for Siri and Shortcuts ("Log my usual breakfast").
struct SavedMealEntity: AppEntity, IndexedEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Saved meal",
                                                                     numericFormat: "\(placeholder: .int) saved meals")
    static let defaultQuery = SavedMealEntityQuery()

    let id: UUID
    @Property(title: "Name", indexingKey: \.displayName) var name: String
    /// "Usual breakfast" for a meal saved from breakfast, whatever it's called.
    @Property(title: "Other Names", indexingKey: \.alternateNames) var otherNames: [String]
    /// "4 foods · 640 kcal"
    var detail: String

    init(_ meal: SavedMeal) {
        id = meal.id
        let kcal = meal.items.reduce(0) { $0 + $1.nutrition.kcal }
        detail = "\(meal.items.count == 1 ? "1 food" : "\(meal.items.count) foods") · \(Nutrition.labelKcal(kcal).kcalText) kcal"
        name = meal.name
        otherNames = ["usual \(meal.meal == .snacks ? "snack" : meal.meal.rawValue)"]
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", subtitle: "\(detail)", image: DisplayRepresentation.Image(systemName: "square.stack.3d.up"))
    }
}

struct SavedMealEntityQuery: EntityStringQuery {
    @MainActor
    func entities(for identifiers: [UUID]) async throws -> [SavedMealEntity] {
        SavedMealLookup.all(IntentEnvironment.actions().context)
            .filter { identifiers.contains($0.id) }.map(SavedMealEntity.init)
    }

    @MainActor
    func entities(matching string: String) async throws -> [SavedMealEntity] {
        SavedMealLookup.matching(string, context: IntentEnvironment.actions().context).map(SavedMealEntity.init)
    }

    /// The ones usually had at this meal first, then the most recently used. These are also the values Siri
    /// learns for "Log \(meal) in Tally".
    @MainActor
    func suggestedEntities() async throws -> [SavedMealEntity] {
        let actions = IntentEnvironment.actions()
        return SavedMeals.sorted(SavedMealLookup.all(actions.context), for: actions.currentMeal).map(SavedMealEntity.init)
    }
}

@MainActor
enum SavedMealLookup {
    static func all(_ context: ModelContext) -> [SavedMeal] {
        (try? context.fetch(FetchDescriptor<SavedMeal>())) ?? []
    }

    static func find(_ id: UUID, context: ModelContext) -> SavedMeal? {
        var d = FetchDescriptor<SavedMeal>(predicate: #Predicate { $0.id == id })
        d.fetchLimit = 1
        return try? context.fetch(d).first
    }

    /// Saved meals named like what was said. "My usual breakfast" with no meal called that finds the one you
    /// usually have at breakfast.
    static func matching(_ text: String, context: ModelContext) -> [SavedMeal] {
        let all = all(context)
        let spoken = FoodLookup.spokenQuery(text)
        let found = SavedMeals.matching(all, query: spoken + " ")
        if !found.isEmpty { return found }
        let words = Set(FoodSearch.queryWords(spoken))
        if let meal = Meal.allCases.first(where: { words.contains($0.rawValue) || words.contains(String($0.rawValue.dropLast())) }),
           let usual = SavedMeals.sorted(all, for: meal).first(where: { $0.meal == meal }) {
            return [usual]
        }
        return []
    }
}
