import Foundation
import SwiftData

/// A spoken food matched to Tally's database, with its amount.
struct ResolvedFood {
    var food: FoodDetail
    var quantity: Double
    var portion: Portion
    /// Clearly the food meant (see `FoodLookup.isClear`), not just the best guess.
    var clear: Bool

    var name: String { food.summary.name }
    var grams: Double { quantity * portion.grams }
    var kcal: Double { food.nutrition(grams: grams).kcal }
    /// "2 × 1 large", "150 g"
    var amount: String {
        let q = quantity.formatted(.number.precision(.fractionLength(0...2)))
        if portion == .gram || portion == .ounce { return "\(q) \(portion.label)" }
        return quantity == 1 ? portion.label : "\(q) × \(portion.label)"
    }
}

/// Finds each spoken food in the database, your own foods first, with the amount said or last time's.
@MainActor
enum MealResolver {
    struct Result {
        var found: [ResolvedFood]
        /// Foods said that weren't found, as said.
        var missing: [String]
        /// Every food clearly the one meant, so there's nothing to check.
        var allClear: Bool { missing.isEmpty && found.allSatisfy(\.clear) }
    }

    static func resolve(_ meal: SpokenMeal, context: ModelContext, now: Date) async -> Result {
        let usage = FoodUsage.load(context, now: now)
        var result = Result(found: [], missing: [])
        for group in meal.groups {
            // "mac and cheese": a dish named by the whole group beats its parts.
            if group.count > 1 {
                let whole = group.map(\.name).joined(separator: " and ")
                let results = await FoodLookup.search(whole, context: context, now: now)
                if let top = results.first, FoodLookup.isClear(top, among: results, query: whole),
                   let found = await resolved(top, item: SpokenItem(name: whole, quantity: group[0].quantity,
                                                                     unit: group[0].unit),
                                              clear: true, usage: usage, context: context) {
                    result.found.append(found)
                    continue
                }
            }
            for item in group {
                let results = await FoodLookup.search(item.name, context: context, now: now)
                guard let top = results.first,
                      let found = await resolved(top, item: item, clear: FoodLookup.isClear(top, among: results, query: item.name),
                                                 usage: usage, context: context)
                else {
                    result.missing.append(item.name)
                    continue
                }
                result.found.append(found)
            }
        }
        return result
    }

    private static func resolved(_ summary: FoodSummary, item: SpokenItem, clear: Bool, usage: FoodUsage,
                                 context: ModelContext) async -> ResolvedFood? {
        guard let food = await FoodLibrary.detail(sourceID: summary.sourceID, context: context) else { return nil }
        let last = usage.last(summary.sourceID).map { ($0.quantity, $0.unitLabel) }
        let amount = SpokenAmount.resolve(food, quantity: item.quantity, unit: item.unit, last: last)
        return ResolvedFood(food: food, quantity: amount.quantity, portion: amount.portion, clear: clear)
    }
}
