import Foundation
import SwiftData
import Testing
@testable import Tally

/// A newer food database updates what was already logged (FoodRefresh).
@MainActor
struct FoodRefreshTests {
    let context: ModelContext

    init() throws {
        let container = try ModelContainer(for: LogEntry.self, UserFood.self, SavedMeal.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        context = ModelContext(container)
    }

    static let can = Portion(label: "1 can (16 fl oz)", grams: 473)

    static func food(_ sourceID: String, kcal: Double, caffeine: Double? = nil, servingOnly: Bool = false,
                     portions: [Portion] = [can]) -> FoodDetail {
        let summary = FoodSummary(id: 0, sourceID: sourceID, name: "Energy", brand: "Brand", kind: "branded",
                                  source: "branded", kcal: kcal, protein: 0, carbs: kcal / 4, fat: 0,
                                  defaultPortion: portions.first, servingOnly: servingOnly)
        return FoodDetail(summary: summary, fiber: nil, sugar: kcal / 4, sodium: 40,
                          portions: portions + (servingOnly ? [] : [.gram, .ounce]), dataYear: nil,
                          micros: caffeine.map { [Micronutrient.caffeine.rawValue: $0] } ?? [:])
    }

    func refresh(_ foods: [FoodDetail]) async -> FoodRefresh.Result {
        let byID = Dictionary(uniqueKeysWithValues: foods.map { ($0.summary.sourceID, $0) })
        return await FoodRefresh.refresh(context: context) { byID[$0] }
    }

    @Test func loggedFoodTakesTheNewNumbersForTheSameAmount() async throws {
        let old = Self.food("branded:1", kcal: 40)
        let entry = FoodLibrary.log(old, quantity: 2, portion: Self.can, meal: .snacks, day: .now, context: context)
        #expect(entry.micros.isEmpty)

        let result = await refresh([Self.food("branded:1", kcal: 45, caffeine: 34)])
        #expect(result.entries == 1)
        #expect(entry.quantity == 2 && entry.grams == 946 && entry.unitLabel == Self.can.label)
        #expect(abs(entry.kcal - 45 * 9.46) < 0.001)
        #expect(abs((entry.micros[Micronutrient.caffeine.rawValue] ?? 0) - 34 * 9.46) < 0.001)

        // Nothing changed the second time.
        #expect(await refresh([Self.food("branded:1", kcal: 45, caffeine: 34)]) == FoodRefresh.Result())
    }

    @Test func customScannedQuickAddAndMissingFoodsKeepTheirNumbers() async throws {
        let custom = Self.food("custom:abc", kcal: 100)
        let scanned = Self.food("off:0001", kcal: 100)
        let gone = Self.food("fndds:9", kcal: 100)
        let entries = [custom, scanned, gone].map {
            FoodLibrary.log($0, quantity: 1, portion: Self.can, meal: .lunch, day: .now, context: context)
        }
        let quick = LogEntry(date: .now, meal: .lunch, quickAdd: "Snack",
                             nutrition: Nutrition(kcal: 300, protein: 1, carbs: 2, fat: 3))
        context.insert(quick)

        // The databases have different numbers under the custom and scanned ids, and no longer have fndds:9.
        let result = await refresh([Self.food("custom:abc", kcal: 1), Self.food("off:0001", kcal: 1)])
        #expect(result == FoodRefresh.Result())
        #expect(entries.allSatisfy { abs($0.kcal - 473) < 0.001 })
        #expect(quick.kcal == 300)
    }

    @Test func aFoodThatSwitchedToPerServingIsLeftAlone() async throws {
        let old = Self.food("menustat:5", kcal: 200)
        let entry = FoodLibrary.log(old, quantity: 1, portion: Self.can, meal: .dinner, day: .now, context: context)
        let perServing = Self.food("menustat:5", kcal: 900, servingOnly: true,
                                   portions: [Portion(label: "1 serving", grams: 100)])
        #expect(await refresh([perServing]).entries == 0)
        #expect(abs(entry.kcal - 200 * 4.73) < 0.001)
    }

    @Test func withoutACopyTheSamePortionMustStillWeighTheSame() async throws {
        let old = Self.food("fndds:7", kcal: 100)
        let same = LogEntry(date: .now, meal: .lunch, food: old, quantity: 1, portion: Self.can)
        let grams = LogEntry(date: .now, meal: .lunch, food: old, quantity: 50, portion: .gram)
        let resized = LogEntry(date: .now, meal: .lunch, food: old, quantity: 1,
                               portion: Portion(label: "1 cup", grams: 240))
        [same, grams, resized].forEach(context.insert)

        let new = Self.food("fndds:7", kcal: 110, portions: [Self.can, Portion(label: "1 cup", grams: 250)])
        #expect(await refresh([new]).entries == 2)
        #expect(abs(same.kcal - 110 * 4.73) < 0.001)
        #expect(abs(grams.kcal - 55) < 0.001)
        #expect(abs(resized.kcal - 240) < 0.001)  // "1 cup" now weighs 250 g: can't tell what was meant
    }

    @Test func savedMealsAndFoodCopiesAreUpdatedButKeepTheirPlace() async throws {
        let old = Self.food("branded:2", kcal: 40)
        let copy = FoodLibrary.remember(old, barcode: "0123", context: context)
        copy.favorite = true
        let seen = Date(timeIntervalSince1970: 1_000_000)
        copy.updatedAt = seen
        let meal = SavedMeal(name: "Afternoon", items: [SavedMeal.Item(food: old, quantity: 1, portion: Self.can)],
                             meal: .snacks, now: seen)
        context.insert(meal)

        let result = await refresh([Self.food("branded:2", kcal: 50, caffeine: 30)])
        #expect(result.savedMeals == 1 && result.foods == 1)
        #expect(abs(meal.items[0].kcal - 50 * 4.73) < 0.001)
        #expect(meal.items[0].micros?[Micronutrient.caffeine.rawValue] != nil)
        #expect(meal.updatedAt == seen)
        #expect(copy.kcal == 50 && copy.favorite && copy.barcode == "0123" && copy.updatedAt == seen)
        #expect(Micronutrient.decode(copy.microsData)[Micronutrient.caffeine.rawValue] == 30)
    }
}
