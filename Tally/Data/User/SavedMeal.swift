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

        init(_ entry: LogEntry) {
            foodSourceID = entry.foodSourceID
            name = entry.name
            brand = entry.brand
            quantity = entry.quantity
            unitLabel = entry.unitLabel
            grams = entry.grams
            kcal = entry.kcal; protein = entry.protein; carbs = entry.carbs; fat = entry.fat
            fiber = entry.fiber; sugar = entry.sugar; sodium = entry.sodium
        }

        var nutrition: Nutrition {
            Nutrition(kcal: kcal, protein: protein, carbs: carbs, fat: fat, fiber: fiber, sugar: sugar, sodium: sodium)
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
        self.init(date: date, meal: meal, quickAdd: item.name, nutrition: item.nutrition)
        foodSourceID = item.foodSourceID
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

    /// Logs every item of `saved` to `meal` on `day` and returns the new entries, in order.
    /// Today they're logged now; another day, at the current time of day. A second apart, so they stay in order.
    @discardableResult
    static func log(_ saved: SavedMeal, to day: Date, meal: Meal, context: ModelContext,
                    now: Date = .now, calendar: Calendar = .current) -> [LogEntry] {
        let start = LogEntry.timestamp(on: day, now: now, calendar: calendar)
        let entries = saved.items.enumerated().map { i, item in
            LogEntry(savedItem: item, date: start.addingTimeInterval(Double(i)), meal: meal)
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
}
