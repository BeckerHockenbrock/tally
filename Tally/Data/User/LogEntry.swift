import Foundation
import SwiftData

/// One logged food. Nutrients are computed when it's logged and stored on the entry, so the diary works without
/// the food's database. When a newer database arrives, `FoodRefresh` updates them for the same amount.
@Model
final class LogEntry {
    var id: UUID
    var date: Date
    var mealRaw: String
    var foodSourceID: String?
    /// The food's database category, for its icon (see `FoodIcons`). nil for quick adds and entries logged before
    /// Tally kept it, which get their icon from the name alone.
    var foodCategory: String?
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
    /// JSON of vitamins, minerals and caffeine keyed by `Micronutrient` id (see `micros`). nil for entries
    /// logged before Tally tracked them, and for foods with no data.
    var microsData: Data?
    /// Set on every food of a saved meal logged in one go, so the diary shows them as one row.
    var groupID: UUID?
    /// The saved meal's name when it was logged ("My Chipotle bowl").
    var groupName: String?

    init(date: Date, meal: Meal, food: FoodDetail, quantity: Double, portion: Portion) {
        id = UUID()
        self.date = date
        mealRaw = meal.rawValue
        foodSourceID = food.summary.sourceID
        foodCategory = food.summary.category
        name = food.summary.name
        brand = food.summary.brand
        self.quantity = quantity
        unitLabel = portion.label
        grams = quantity * portion.grams
        kcal = 0; protein = 0; carbs = 0; fat = 0
        apply(food.nutrition(grams: grams))
    }

    /// Quick add: just calories and macros, no food behind it (`foodSourceID` is nil).
    init(date: Date, meal: Meal, quickAdd name: String, nutrition: Nutrition) {
        id = UUID()
        self.date = date
        mealRaw = meal.rawValue
        foodSourceID = nil
        self.name = name
        brand = nil
        quantity = 1
        unitLabel = Self.quickAddUnit
        grams = 0
        kcal = 0; protein = 0; carbs = 0; fat = 0
        apply(nutrition)
    }

    /// A copy of `other` at another time and meal, with the same numbers (see `MealCopy`).
    init(copying other: LogEntry, date: Date, meal: Meal) {
        id = UUID()
        self.date = date
        mealRaw = meal.rawValue
        foodSourceID = other.foodSourceID
        foodCategory = other.foodCategory
        name = other.name
        brand = other.brand
        quantity = other.quantity
        unitLabel = other.unitLabel
        grams = other.grams
        groupID = other.groupID
        groupName = other.groupName
        kcal = 0; protein = 0; carbs = 0; fat = 0
        apply(other.exactNutrition)
    }

    static let quickAddUnit = "quick add"
    var isQuickAdd: Bool { foodSourceID == nil && unitLabel == Self.quickAddUnit }

    func updateQuickAdd(name: String, nutrition: Nutrition, meal: Meal) {
        leaveGroup(ifMovedTo: meal)
        self.name = name
        self.meal = meal
        apply(nutrition)
    }

    /// Today: now. Another day: that day at the current time of day.
    static func timestamp(on day: Date, now: Date = .now, calendar: Calendar = .current) -> Date {
        if calendar.isDate(day, inSameDayAs: now) { return now }
        let t = calendar.dateComponents([.hour, .minute, .second], from: now)
        return calendar.date(bySettingHour: t.hour ?? 12, minute: t.minute ?? 0, second: t.second ?? 0, of: day) ?? day
    }

    var meal: Meal {
        get { Meal(rawValue: mealRaw) ?? .snacks }
        set { mealRaw = newValue.rawValue }
    }

    /// What the diary shows and adds up: calories and macros rounded like a nutrition label (see
    /// `Nutrition.labelRounded`), so every row and total matches what's on screen. Quick adds are your own
    /// numbers and stay as typed.
    var nutrition: Nutrition {
        isQuickAdd ? exactNutrition : exactNutrition.labelRounded
    }

    /// The stored amounts: per-100 g data times the amount, unrounded.
    var exactNutrition: Nutrition {
        Nutrition(kcal: kcal, protein: protein, carbs: carbs, fat: fat, fiber: fiber, sugar: sugar, sodium: sodium,
                  micros: micros)
    }

    var micros: [Int: Double] {
        get { Micronutrient.decode(microsData) }
        set { microsData = Micronutrient.encode(newValue) }
    }

    func update(food: FoodDetail, quantity: Double, portion: Portion, meal: Meal) {
        leaveGroup(ifMovedTo: meal)
        self.quantity = quantity
        unitLabel = portion.label
        grams = quantity * portion.grams
        self.meal = meal
        apply(food.nutrition(grams: grams))
    }

    /// A food moved out of its logged meal shows on its own.
    private func leaveGroup(ifMovedTo meal: Meal) {
        if meal != self.meal { groupID = nil; groupName = nil }
    }

    private func apply(_ n: Nutrition) {
        kcal = n.kcal; protein = n.protein; carbs = n.carbs; fat = n.fat
        fiber = n.fiber; sugar = n.sugar; sodium = n.sodium
        micros = n.micros
    }

    /// "2 large (50 g)", "150 g", "1.5 cup"
    var amountDescription: String {
        if isQuickAdd { return "Quick add" }
        let q = quantity.formatted(.number.precision(.fractionLength(0...2)))
        if unitLabel == "g" || unitLabel == "oz" { return "\(q) \(unitLabel)" }
        // Portion labels already start with a count ("1 large"); show "2 × 1 large" only when needed.
        return quantity == 1 ? unitLabel : "\(q) × \(unitLabel)"
    }

    static func day(_ date: Date, calendar: Calendar = .current) -> FetchDescriptor<LogEntry> {
        let start = calendar.startOfDay(for: date)
        let end = calendar.date(byAdding: .day, value: 1, to: start)!
        return FetchDescriptor(predicate: #Predicate { $0.date >= start && $0.date < end },
                               sortBy: [SortDescriptor(\.date)])
    }
}

/// Daily targets, stored in UserDefaults.
enum Goals {
    static let kcalKey = "goal.kcal", proteinKey = "goal.protein", carbsKey = "goal.carbs", fatKey = "goal.fat"
    static let defaults: [String: Double] = [kcalKey: 2200, proteinKey: 150, carbsKey: 230, fatKey: 75]

    /// Whether macros are set in grams or as a share of calories. Grams are stored either way.
    static let macroModeKey = "goal.macroMode"
    enum MacroMode: String { case grams, percent }

    static func kcal(protein: Double, carbs: Double, fat: Double) -> Double { protein * 4 + carbs * 4 + fat * 9 }

    static func percent(grams: Double, kcalPerGram: Double, of kcal: Double) -> Double {
        kcal > 0 ? grams * kcalPerGram / kcal * 100 : 0
    }

    /// Whole grams for a share of `kcal`.
    static func grams(percent: Double, kcalPerGram: Double, of kcal: Double) -> Double {
        (max(0, percent) / 100 * kcal / kcalPerGram).rounded()
    }
}
