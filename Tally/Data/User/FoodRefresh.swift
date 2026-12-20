import Foundation
import SwiftData
import SwiftUI

/// When a new food database arrives (an app update with a rebuilt core.sqlite, or a new grocery pack), brings
/// what you've already logged up to date: diary entries, saved meals and your copies of foods take the new
/// numbers. Amounts stay as logged (the same grams), only the nutrients per gram change.
///
/// Foods that aren't in the databases (custom foods, Open Food Facts scans, quick adds) keep their numbers, and so
/// does a food whose amounts no longer mean the same thing (it switched between "per serving" and grams).
@MainActor
enum FoodRefresh {
    static let stampKey = "foodRefresh.stamp"

    /// Changes whenever either database changes. The bundled core.sqlite has no release name, so its size and
    /// date stand in for one; a spurious change only costs one extra (harmless) refresh.
    static func currentStamp(packRelease: String? = UserDefaults.standard.string(forKey: "brandedPack.release"))
        -> String {
        var core = "none"
        if let url = Bundle.main.url(forResource: "core", withExtension: "sqlite"),
           let v = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]) {
            core = "\(v.fileSize ?? 0)-\(Int(v.contentModificationDate?.timeIntervalSince1970 ?? 0))"
        }
        let pack = FileManager.default.fileExists(atPath: BrandedPack.installedURL.path) ? (packRelease ?? "?") : "none"
        return "core:\(core) pack:\(pack)"
    }

    /// Refreshes once per database change.
    static func runIfNeeded(context: ModelContext, defaults: UserDefaults = .standard) async {
        let stamp = currentStamp()
        guard defaults.string(forKey: stampKey) != stamp, let db = FoodDatabase.shared else { return }
        await refresh(context: context) { await db.detail(sourceID: $0) }
        defaults.set(stamp, forKey: stampKey)
    }

    struct Result: Equatable {
        var entries = 0
        var savedMeals = 0
        var foods = 0
    }

    /// `lookup` finds a food in the current databases (nil when it isn't there).
    @discardableResult
    static func refresh(context: ModelContext, lookup: (String) async -> FoodDetail?) async -> Result {
        let entries = (try? context.fetch(FetchDescriptor<LogEntry>(predicate: #Predicate { $0.foodSourceID != nil })))
            ?? []
        let meals = (try? context.fetch(FetchDescriptor<SavedMeal>())) ?? []
        let copies = (try? context.fetch(FetchDescriptor<UserFood>())) ?? []

        var ids = Set(entries.compactMap(\.foodSourceID))
        ids.formUnion(meals.flatMap(\.items).compactMap(\.foodSourceID))
        ids.formUnion(copies.map(\.sourceID))
        var fresh: [String: FoodDetail] = [:]
        for id in ids where isDatabaseFood(id) {
            if let food = await lookup(id) { fresh[id] = food }
        }
        guard !fresh.isEmpty else { return Result() }

        // Read before the copies are updated: whether each food was "per serving" when it was logged.
        let wasServingOnly = Dictionary(copies.map { ($0.sourceID, $0.servingOnly) }, uniquingKeysWith: { a, _ in a })
        func refreshed(_ id: String?, quantity: Double, unitLabel: String, grams: Double) -> Nutrition? {
            guard let id, let food = fresh[id],
                  sameMeaning(of: grams, quantity: quantity, unitLabel: unitLabel, in: food, wasServingOnly: wasServingOnly[id])
            else { return nil }
            return food.nutrition(grams: grams)
        }

        var result = Result()
        for entry in entries {
            guard let n = refreshed(entry.foodSourceID, quantity: entry.quantity, unitLabel: entry.unitLabel,
                                    grams: entry.grams), n != entry.exactNutrition else { continue }
            entry.refreshNutrition(n)
            result.entries += 1
        }
        for meal in meals {
            var items = meal.items
            var changed = false
            for i in items.indices {
                guard let n = refreshed(items[i].foodSourceID, quantity: items[i].quantity,
                                        unitLabel: items[i].unitLabel, grams: items[i].grams),
                      n != items[i].exactNutrition else { continue }
                items[i].setNutrition(n)
                changed = true
            }
            if changed {
                let updatedAt = meal.updatedAt
                meal.items = items
                meal.updatedAt = updatedAt  // a data refresh isn't an edit
                result.savedMeals += 1
            }
        }
        for copy in copies {
            guard let food = fresh[copy.sourceID], copy.differs(from: food) else { continue }
            copy.refresh(from: food)
            result.foods += 1
        }
        try? context.save()
        return result
    }

    /// Only the bundled and downloaded databases are refreshed from; custom foods and scans have no newer copy.
    static func isDatabaseFood(_ sourceID: String) -> Bool {
        !sourceID.hasPrefix("\(CustomFood.source):") && !sourceID.hasPrefix("off:")
    }

    /// Whether `grams` still measures the same amount in the new data. For a "per serving" food grams are really
    /// servings × 100, so if the food switched between per-serving and real grams the logged amount can't carry
    /// over.
    static func sameMeaning(of grams: Double, quantity: Double, unitLabel: String, in food: FoodDetail,
                            wasServingOnly: Bool?) -> Bool {
        if let wasServingOnly { return wasServingOnly == food.summary.servingOnly }
        if unitLabel == Portion.gram.label || unitLabel == Portion.ounce.label { return !food.summary.servingOnly }
        // No copy to compare with: trust it only if the same portion still weighs the same.
        guard let portion = food.portions.first(where: { $0.label == unitLabel }), quantity > 0 else { return false }
        return abs(portion.grams * quantity - grams) <= max(0.01, grams * 0.01)
    }
}

extension LogEntry {
    /// New numbers for the same amount, from a newer food database (see `FoodRefresh`).
    func refreshNutrition(_ n: Nutrition) {
        kcal = n.kcal; protein = n.protein; carbs = n.carbs; fat = n.fat
        fiber = n.fiber; sugar = n.sugar; sodium = n.sodium
        micros = n.micros
    }
}

extension SavedMeal.Item {
    mutating func setNutrition(_ n: Nutrition) {
        kcal = n.kcal; protein = n.protein; carbs = n.carbs; fat = n.fat
        fiber = n.fiber; sugar = n.sugar; sodium = n.sodium
        micros = n.micros.isEmpty ? nil : n.micros
    }
}

extension UserFood {
    /// Takes a newer database's numbers, keeping the star, barcode, and place in recents.
    func refresh(from food: FoodDetail) {
        let updated = updatedAt
        update(from: food, barcode: nil)  // keeps its own sourceID even if the pack filed it under another
        updatedAt = updated
    }

    /// Whether `food` has different numbers, portions or name than this copy.
    func differs(from food: FoodDetail) -> Bool {
        let s = food.summary
        let own = food.portions.filter { $0 != .gram && $0 != .ounce }
        return name != s.name || brand != s.brand || kcal != s.kcal || protein != s.protein || carbs != s.carbs
            || fat != s.fat || fiber != food.fiber || sugar != food.sugar || sodium != food.sodium
            || Micronutrient.decode(microsData) != food.micros || servingOnly != s.servingOnly
            || dataYear != food.dataYear || portionLabels != own.map(\.label) || portionGrams != own.map(\.grams)
    }
}

/// Runs `FoodRefresh` at launch and whenever a grocery pack finishes installing.
struct FoodRefreshDriver: View {
    @Environment(\.modelContext) private var context
    private var pack = BrandedPack.shared

    var body: some View {
        Color.clear
            .task(id: pack.state) {
                switch pack.state {
                case .downloading, .verifying: return  // the old pack is still in use; wait for the new one
                default: await FoodRefresh.runIfNeeded(context: context)
                }
            }
    }
}
