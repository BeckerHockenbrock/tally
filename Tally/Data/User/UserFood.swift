import Foundation
import SwiftData

/// A copy of every food you log or scan, so it opens again (recents, edits) even when it came from
/// Open Food Facts or the branded pack isn't installed. Nutrients are per 100 g.
@Model
final class UserFood {
    @Attribute(.unique) var sourceID: String
    var name: String
    var brand: String?
    var kind: String
    var source: String
    /// The database's category, for the food's icon.
    var category: String?
    var kcal: Double
    var protein: Double
    var carbs: Double
    var fat: Double
    var fiber: Double?
    var sugar: Double?
    var sodium: Double?
    /// JSON of vitamins, minerals and caffeine per 100 g, keyed by `Micronutrient` id.
    var microsData: Data?
    var servingOnly: Bool
    var dataYear: Int?
    /// The food's own portions, without the g/oz units (those are added back when it's opened).
    var portionLabels: [String]
    var portionGrams: [Double]
    /// Normalized barcode (see `Barcode.normalized`), for scanned products.
    var barcode: String?
    var updatedAt: Date
    /// Starred on Food Detail: listed under Favorites in Add Food and first in search.
    var favorite = false

    init(_ food: FoodDetail, barcode: String? = nil) {
        sourceID = food.summary.sourceID
        name = ""; kind = ""; source = ""
        kcal = 0; protein = 0; carbs = 0; fat = 0
        servingOnly = false
        portionLabels = []; portionGrams = []
        updatedAt = .now
        update(from: food, barcode: barcode)
    }

    func update(from food: FoodDetail, barcode: String?) {
        let s = food.summary
        name = s.name; brand = s.brand; kind = s.kind; source = s.source; category = s.category
        kcal = s.kcal; protein = s.protein; carbs = s.carbs; fat = s.fat
        fiber = food.fiber; sugar = food.sugar; sodium = food.sodium
        microsData = Micronutrient.encode(food.micros)
        servingOnly = s.servingOnly; dataYear = food.dataYear
        let own = food.portions.filter { $0 != .gram && $0 != .ounce }
        portionLabels = own.map(\.label)
        portionGrams = own.map(\.grams)
        if let barcode { self.barcode = barcode }
        updatedAt = .now
    }

    var detail: FoodDetail {
        let own = zip(portionLabels, portionGrams).map { Portion(label: $0, grams: $1) }
        let summary = FoodSummary(id: 0, sourceID: sourceID, name: name, brand: brand, kind: kind, source: source,
                                  kcal: kcal, protein: protein, carbs: carbs, fat: fat,
                                  defaultPortion: own.first, servingOnly: servingOnly, category: category)
        return FoodDetail(summary: summary, fiber: fiber, sugar: sugar, sodium: sodium,
                          portions: own + (servingOnly ? [] : [.gram, .ounce]), dataYear: dataYear,
                          micros: Micronutrient.decode(microsData))
    }
}

/// Finds foods wherever they live: the food databases first, then foods you've logged or scanned before.
@MainActor
enum FoodLibrary {
    /// Foods the coach or Siri estimated that aren't logged yet. Logging one saves it like any other food.
    private static var held: [String: FoodDetail] = [:]
    static func hold(_ food: FoodDetail) { held[food.summary.sourceID] = food }

    static func detail(sourceID: String, context: ModelContext) async -> FoodDetail? {
        if let found = await FoodDatabase.shared?.detail(sourceID: sourceID) { return found }
        return saved(sourceID: sourceID, context: context)?.detail ?? held[sourceID]
    }

    static func saved(sourceID: String, context: ModelContext) -> UserFood? {
        var d = FetchDescriptor<UserFood>(predicate: #Predicate { $0.sourceID == sourceID })
        d.fetchLimit = 1
        return try? context.fetch(d).first
    }

    static func saved(barcode: String, context: ModelContext) -> UserFood? {
        var d = FetchDescriptor<UserFood>(predicate: #Predicate { $0.barcode == barcode },
                                          sortBy: [SortDescriptor(\.updatedAt, order: .reverse)])
        d.fetchLimit = 1
        return try? context.fetch(d).first
    }

    /// Keeps a copy of the food (insert or refresh).
    @discardableResult
    static func remember(_ food: FoodDetail, barcode: String? = nil, context: ModelContext) -> UserFood {
        if let existing = saved(sourceID: food.summary.sourceID, context: context) {
            existing.update(from: food, barcode: barcode)
            return existing
        }
        let new = UserFood(food, barcode: barcode)
        context.insert(new)
        return new
    }

    /// Logs a food (and keeps a copy of it, so it reopens from recents even without its database).
    @discardableResult
    static func log(_ food: FoodDetail, quantity: Double, portion: Portion, meal: Meal, day: Date,
                    context: ModelContext, now: Date = .now, calendar: Calendar = .current) -> LogEntry {
        remember(food, context: context)
        let entry = LogEntry(date: LogEntry.timestamp(on: day, now: now, calendar: calendar), meal: meal, food: food,
                             quantity: quantity, portion: portion)
        context.insert(entry)
        return entry
    }

    /// Saves a food you entered (new, or an edit of `sourceID`). Logged entries keep their own numbers.
    @discardableResult
    static func saveCustom(_ food: CustomFood, sourceID: String? = nil, context: ModelContext) -> FoodDetail? {
        guard let detail = food.detail(sourceID: sourceID ?? CustomFood.newSourceID()) else { return nil }
        let saved = remember(detail, barcode: food.barcode, context: context)
        if food.barcode == nil { saved.barcode = nil }
        return detail
    }

    static func isFavorite(sourceID: String, context: ModelContext) -> Bool {
        saved(sourceID: sourceID, context: context)?.favorite ?? false
    }

    /// Stars or unstars a food, keeping a copy so it opens even without its database.
    static func setFavorite(_ food: FoodDetail, _ favorite: Bool, context: ModelContext) {
        remember(food, context: context).favorite = favorite
    }
}
