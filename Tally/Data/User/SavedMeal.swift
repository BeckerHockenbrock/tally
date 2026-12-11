import Foundation
import SwiftData

/// A named group of foods logged together in one tap ("My Chipotle bowl" = chicken, rice, beans, salsa, cheese).
/// Each item keeps its own amount and numbers, like a copied meal, so it logs the same even if a food is
/// edited or deleted later.
@Model
final class SavedMeal {
    var id: UUID
    var name: String
    /// JSON of `[Item]`, in order. Stored as data rather than a relationship so the order is kept and
    /// saving is one write.
    var itemsData: Data
    var createdAt: Date
    var updatedAt: Date
    /// When it was last logged, for ordering the Meals tab.
    var lastLoggedAt: Date?
    /// The meal it was saved from or last logged to, so it's listed first there.
    var mealRaw: String

    struct Item: Codable, Hashable, Sendable {
        var foodSourceID: String?
        var name: String
        var brand: String?
        var quantity: Double
        var unitLabel: String
        var grams: Double
        var kcal: Double
        var protein: Double
        var carbs: Double
        var fat: Double
        var fiber: Double?
        var sugar: Double?
        var sodium: Double?
        /// Vitamins, minerals and caffeine keyed by `Micronutrient` id. Missing in meals saved before Tally
        /// tracked them.
        var micros: [Int: Double]?
        /// The food's database category, for its icon. nil in meals saved before Tally kept it.
        var category: String?

        init(_ entry: LogEntry) {
            foodSourceID = entry.foodSourceID
            category = entry.foodCategory
            name = entry.name
            brand = entry.brand
            quantity = entry.quantity
            unitLabel = entry.unitLabel
            grams = entry.grams
            kcal = entry.kcal; protein = entry.protein; carbs = entry.carbs; fat = entry.fat
            fiber = entry.fiber; sugar = entry.sugar; sodium = entry.sodium
            micros = entry.micros.isEmpty ? nil : entry.micros
        }

        /// An amount of a food, picked while building a meal (not logged).
        init(food: FoodDetail, quantity: Double, portion: Portion) {
            let s = food.summary
            let grams = quantity * portion.grams
            let n = food.nutrition(grams: grams)
            foodSourceID = s.sourceID
            category = s.category
            name = s.name
            brand = s.brand
            self.quantity = quantity
            unitLabel = portion.label
            self.grams = grams
            kcal = n.kcal; protein = n.protein; carbs = n.carbs; fat = n.fat
            fiber = n.fiber; sugar = n.sugar; sodium = n.sodium
            micros = n.micros.isEmpty ? nil : n.micros
        }

        /// Calories and macros with no food behind them, like a quick add.
        init(quickAdd name: String, nutrition n: Nutrition) {
            foodSourceID = nil
            self.name = name
            brand = nil
            quantity = 1
            unitLabel = LogEntry.quickAddUnit
            grams = 0
            kcal = n.kcal; protein = n.protein; carbs = n.carbs; fat = n.fat
            fiber = n.fiber; sugar = n.sugar; sodium = n.sodium
            micros = n.micros.isEmpty ? nil : n.micros
        }

        /// Rounded like a nutrition label, as the diary shows it (see `LogEntry.nutrition`).
        var nutrition: Nutrition {
            isQuickAdd ? exactNutrition : exactNutrition.labelRounded
        }

        var exactNutrition: Nutrition {
            Nutrition(kcal: kcal, protein: protein, carbs: carbs, fat: fat, fiber: fiber, sugar: sugar, sodium: sodium,
                      micros: micros ?? [:])
        }

        var isQuickAdd: Bool { foodSourceID == nil && unitLabel == LogEntry.quickAddUnit }

        /// Same wording as the diary: "2 × 1 large (50 g)", "150 g", "Quick add".
        var amountDescription: String {
            if isQuickAdd { return "Quick add" }
            let q = quantity.formatted(.number.precision(.fractionLength(0...2)))
            if unitLabel == "g" || unitLabel == "oz" { return "\(q) \(unitLabel)" }
            return quantity == 1 ? unitLabel : "\(q) × \(unitLabel)"
        }
    }

    init(name: String, items: [Item], meal: Meal, now: Date = .now) {
        id = UUID()
        self.name = name
        itemsData = (try? JSONEncoder().encode(items)) ?? Data()
        createdAt = now
        updatedAt = now
        mealRaw = meal.rawValue
    }

    var items: [Item] {
        get { (try? JSONDecoder().decode([Item].self, from: itemsData)) ?? [] }
        set {
            itemsData = (try? JSONEncoder().encode(newValue)) ?? Data()
            updatedAt = .now
        }
    }

    var meal: Meal {
        get { Meal(rawValue: mealRaw) ?? .snacks }
        set { mealRaw = newValue.rawValue }
    }

    var total: Nutrition { items.reduce(.zero) { $0 + $1.nutrition } }

    /// "5 items · 820 kcal"
    var summary: String {
        let n = items.count
        return "\(n == 1 ? "1 item" : "\(n) items") · \(Int(total.kcal.rounded())) kcal"
    }
}

extension LogEntry {
    /// One item of a saved meal, logged.
    convenience init(savedItem item: SavedMeal.Item, date: Date, meal: Meal) {
        self.init(date: date, meal: meal, quickAdd: item.name, nutrition: item.exactNutrition)
        foodSourceID = item.foodSourceID
        foodCategory = item.category
        brand = item.brand
        quantity = item.quantity
        unitLabel = item.unitLabel
        grams = item.grams
    }
}

@MainActor
enum SavedMeals {
    /// Saves `entries` (in time order) as a meal called `name`.
    @discardableResult
    static func save(_ entries: [LogEntry], name: String, meal: Meal, context: ModelContext,
                     now: Date = .now) -> SavedMeal {
        let items = entries.sorted { $0.date < $1.date }.map(SavedMeal.Item.init)
        let saved = SavedMeal(name: cleanName(name), items: items, meal: meal, now: now)
        context.insert(saved)
        return saved
    }

    /// A meal built from scratch in Add Food.
    @discardableResult
    static func create(name: String, items: [SavedMeal.Item], meal: Meal, context: ModelContext,
                       now: Date = .now) -> SavedMeal {
        let saved = SavedMeal(name: cleanName(name), items: items, meal: meal, now: now)
        context.insert(saved)
        return saved
    }

    /// Logs every item of `saved` to `meal` on `day` and returns the new entries, in order.
    /// Today they're logged now; another day, at the current time of day. A second apart, so they stay in order.
    @discardableResult
    static func log(_ saved: SavedMeal, to day: Date, meal: Meal, context: ModelContext,
                    now: Date = .now, calendar: Calendar = .current) -> [LogEntry] {
        let start = LogEntry.timestamp(on: day, now: now, calendar: calendar)
        let group = UUID()
        let entries = saved.items.enumerated().map { i, item in
            let entry = LogEntry(savedItem: item, date: start.addingTimeInterval(Double(i)), meal: meal)
            entry.groupID = group
            entry.groupName = saved.name
            return entry
        }
        entries.forEach(context.insert)
        saved.lastLoggedAt = now
        saved.meal = meal
        return entries
    }

    /// Meals for the Meals tab: ones usually had at `meal` first, then most recently used or saved.
    static func sorted(_ meals: [SavedMeal], for meal: Meal) -> [SavedMeal] {
        meals.sorted { a, b in
            if (a.meal == meal) != (b.meal == meal) { return a.meal == meal }
            return (a.lastLoggedAt ?? a.createdAt) > (b.lastLoggedAt ?? b.createdAt)
        }
    }

    /// Saved meals whose name matches every word of the search (the last as a prefix while typing).
    static func matching(_ meals: [SavedMeal], query: String) -> [SavedMeal] {
        let words = FoodSearch.queryWords(query)
        guard !words.isEmpty else { return [] }
        let prefixLast = !query.hasSuffix(" ")
        return meals
            .compactMap { m -> (SavedMeal, Double)? in
                let probe = FoodSummary(id: 0, sourceID: "", name: m.name, brand: nil, kind: "", source: "",
                                        kcal: 0, protein: 0, carbs: 0, fat: 0, defaultPortion: nil)
                return FoodSearch.personalMatchQuality(probe, queryWords: words, prefixLast: prefixLast).map { (m, $0) }
            }
            .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.name < $1.0.name }
            .map(\.0)
    }

    /// A name to start from: "Chicken burrito bowl", or "Chicken & rice" for two foods.
    static func suggestedName(_ entries: [LogEntry]) -> String {
        let names = entries.sorted { $0.date < $1.date }.map(\.name)
        switch names.count {
        case 0: return ""
        case 1: return names[0]
        case 2: return "\(names[0]) & \(names[1])"
        default: return "\(names[0]) & \(names.count - 1) more"
        }
    }

    static func cleanName(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// "Chicken & 2 more" from item names, for a meal you're building.
    static func suggestedName(items: [SavedMeal.Item]) -> String {
        switch items.count {
        case 0: ""
        case 1: items[0].name
        case 2: "\(items[0].name) & \(items[1].name)"
        default: "\(items[0].name) & \(items.count - 1) more"
        }
    }
}

/// Where Add Food, Food Detail and Quick add send a food when they're filling a saved meal instead of the diary.
struct MealPicker {
    /// The meal being filled, for titles ("Add to My bowl").
    var mealName: String
    /// Adds an item and returns an id to take it out again (Undo).
    var add: (SavedMeal.Item) -> UUID
    var remove: (UUID) -> Void
}
