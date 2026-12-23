import CoreGraphics
import Foundation
import SwiftData

/// A spoken food matched to Tally's database, with its amount.
struct ResolvedFood {
    var food: FoodDetail
    var quantity: Double
    var portion: Portion
    /// Clearly the food meant (see `FoodLookup.isClear`), not just the best guess.
    var clear: Bool
    /// Where you said it came from, and whether that's where this was found.
    var origin: Origin = .none
    /// Other matches, best first, to swap to.
    var alternatives: [FoodSummary] = []
    /// The food as said, to work the amount out again for another match.
    var said: SpokenItem? = nil
    /// The restaurant's own photo of it.
    var photo: CGImage? = nil
    /// Things they didn't have that these numbers still count.
    var leftIn: [String] = []

    enum Origin: Hashable, Sendable {
        case none
        /// On this place's own menu.
        case menu(String)
        /// One ingredient of something you build there ("chicken" of a chicken bowl).
        case ingredient(String)
        /// Tally has this chain's menu, but not this: a typical one instead.
        case notOnMenu(String)
        /// Tally doesn't have this place's menu: a typical one instead.
        case noMenu(String)
        /// Worked out from similar dishes, with what the restaurant's website says about it.
        case estimated(DishSource)
        /// The restaurant's own numbers, from its nutrition guide.
        case published(PublishedSource)
    }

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
        let personal = FoodLookup.personal(context: context, now: now)
        var result = Result(found: [], missing: [])
        for group in meal.groups {
            // "mac and cheese": a dish named by the whole group beats its parts.
            if group.count > 1 {
                let whole = group.map(\.name).joined(separator: " and ")
                let dish = SpokenItem(name: whole, quantity: group[0].quantity, unit: group[0].unit, place: group[0].place)
                if let place = dish.place, let match = await MenuLookup.find(dish, at: place, personal: personal), match.exact,
                   let found = await onMenu(match, item: dish, place: place, usage: usage, context: context) {
                    result.found.append(found)
                    continue
                }
                // A chain's menu was just checked; and a combo naming every food ("Extra Value Meal with Big Mac, ...")
                // isn't the dish.
                let results = dish.place?.isChain == true ? [] : await FoodLookup.search(whole, context: context, now: now)
                if let top = results.first,
                   FoodSearch.tokens(top.name).count <= FoodSearch.tokens(whole).count + 3, FoodLookup.isClear(top, among: results, query: whole),
                   var found = await resolved(top, item: dish, clear: dish.place == nil, usage: usage, context: context) {
                    found.origin = elsewhere(dish.place)
                    found.alternatives = others(results, than: top)
                    result.found.append(found)
                    continue
                }
            }
            for item in group {
                if let place = item.place {
                    let filled = meal.items.contains { $0.place == place && $0 != item }
                    if let onMenu = await menuFoods(item, at: place, filled: filled, personal: personal, usage: usage,
                                                    context: context) {
                        result.found += onMenu
                        continue
                    }
                }
                var results = await FoodLookup.search(item.name, context: context, now: now)
                // "Salad without dressing" is a food of its own.
                if let left = item.without.first {
                    let bare = await FoodLookup.search("\(item.name) no \(left)", context: context, now: now).filter { food in
                        let words = FoodSearch.tokens(food.name).map(FoodSearch.singular)
                        return (words.contains("no") || words.contains("without"))
                            && Set(FoodSearch.tokens(item.name + " " + left).map(FoodSearch.singular)).isSubset(of: words)
                    }
                    if !bare.isEmpty { results = bare }
                }
                // Away from its menu, a guess has to be the same kind of food: "turkey bacon" isn't a turkey sub.
                if item.place != nil, let kind = FoodSearch.queryWords(item.name).last {
                    results = results.filter { food in
                        FoodSearch.tokens(food.name).contains { FoodSearch.wordMatch(kind, $0, isPrefix: false) > 0 }
                    }
                }
                // A restaurant's morning bun isn't a supermarket's, when there's a plain one.
                if item.place != nil, results.contains(where: { $0.kind != "branded" }) { results.removeAll { $0.kind == "branded" } }
                guard let top = results.first,
                      var found = await resolved(top, item: item,
                                                 clear: item.place == nil
                                                     && FoodLookup.isClear(top, among: results, query: item.name),
                                                 usage: usage, context: context)
                else {
                    result.missing.append(item.name)
                    continue
                }
                found.origin = elsewhere(item.place)
                found.alternatives = others(results, than: top)
                result.found.append(found)
            }
        }
        // Numbers for the whole dish. A food built from its ingredients never had them.
        for i in result.found.indices {
            guard let without = result.found[i].said?.without, !without.isEmpty else { continue }
            if case .ingredient = result.found[i].origin { continue }
            let name = Set(NutritionTable.canonical(result.found[i].name))
            result.found[i].leftIn = without.filter { !name.contains("no") && !name.contains("without") || name.isDisjoint(with: NutritionTable.canonical($0)) }
            if !result.found[i].leftIn.isEmpty { result.found[i].clear = false }
        }
        return result
    }

    /// Another match for the same words, with the amount said worked out for it.
    static func swap(_ food: ResolvedFood, to summary: FoodSummary, context: ModelContext, now: Date) async -> ResolvedFood? {
        let said = food.said ?? SpokenItem(name: food.name)
        guard var new = await resolved(summary, item: said, clear: true, usage: FoodUsage.load(context, now: now),
                                       context: context) else { return nil }
        if let brand = summary.brand, summary.kind == "restaurant" {
            new.origin = .menu(brand)
        } else {
            new.origin = elsewhere(said.place)
        }
        new.alternatives = [food.food.summary] + food.alternatives.filter { $0.sourceID != summary.sourceID }
        return new
    }

    /// The food on its place's menu, or the ingredients of something you build there. nil when it isn't there; empty
    /// when there's nothing to add, like a bowl whose fillings are said separately (`filled`).
    private static func menuFoods(_ item: SpokenItem, at place: SpokenPlace, filled: Bool, personal: [FoodSearch.Personal],
                                  usage: FoodUsage, context: ModelContext) async -> [ResolvedFood]? {
        if let match = await MenuLookup.find(item, at: place, personal: personal),
           let found = await onMenu(match, item: item, place: place, usage: usage, context: context) {
            return [found]
        }
        guard place.isChain else { return nil }
        let parts: [String]
        if filled, let adds = MenuLookup.container(item.name) {
            let tortilla = await MenuLookup.find(SpokenItem(name: MenuLookup.tortilla), at: place, personal: personal)
            guard tortilla?.exact == true else { return nil }
            parts = adds
        } else if let named = MenuLookup.parts(of: item.name) {
            parts = named
        } else {
            return nil
        }
        var foods: [ResolvedFood] = []
        for part in parts {
            let piece = SpokenItem(name: part, quantity: item.quantity, place: place)
            // Only ingredients named just that: "Chicken", never "Chicken Quesadilla".
            guard let match = await MenuLookup.find(piece, at: place, personal: personal), match.clear,
                  var found = await onMenu(match, item: piece, place: place, usage: usage, context: context)
            else { return nil }
            found.origin = .ingredient(place.name)
            found.clear = false
            foods.append(found)
        }
        return foods
    }

    private static func onMenu(_ match: MenuLookup.Match, item: SpokenItem, place: SpokenPlace, usage: FoodUsage,
                               context: ModelContext) async -> ResolvedFood? {
        var amount = item
        amount.quantity = match.quantity
        if match.unitUsed { amount.unit = nil }
        guard var found = await resolved(match.foods[0], item: amount, clear: match.clear, usage: usage, context: context)
        else { return nil }
        found.said = item
        found.origin = .menu(place.name)
        found.alternatives = others(match.foods, than: match.foods[0])
        return found
    }

    private static func elsewhere(_ place: SpokenPlace?) -> ResolvedFood.Origin {
        guard let place else { return .none }
        return place.isChain ? .notOnMenu(place.name) : .noMenu(place.name.capitalized)
    }

    private static func others(_ results: [FoodSummary], than top: FoodSummary) -> [FoodSummary] {
        Array(results.filter { $0.sourceID != top.sourceID }.prefix(4))
    }

    private static func resolved(_ summary: FoodSummary, item: SpokenItem, clear: Bool, usage: FoodUsage,
                                 context: ModelContext) async -> ResolvedFood? {
        guard let food = await FoodLibrary.detail(sourceID: summary.sourceID, context: context) else { return nil }
        let last = usage.last(summary.sourceID).map { ($0.quantity, $0.unitLabel) }
        let amount = SpokenAmount.resolve(food, quantity: item.quantity, unit: item.unit, last: last)
        return ResolvedFood(food: food, quantity: amount.quantity, portion: amount.portion, clear: clear, said: item)
    }
}
