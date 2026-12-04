import Foundation
import SwiftData
import Testing
@testable import Tally

/// Foods you enter from a nutrition label.
struct CustomFoodTests {
    static func bar() -> CustomFood {
        var f = CustomFood()
        f.name = "  Peanut protein bar "
        f.brand = "Corner Gym"
        f.servingLabel = "1 bar"
        f.servingAmount = 40
        f.kcal = 200
        f.protein = 20
        f.carbs = 22
        f.fat = 7
        f.fiber = 3
        f.sodium = 180
        return f
    }

    @Test func labelPerServingBecomesPer100g() throws {
        let d = try #require(Self.bar().detail(sourceID: "custom:test"))
        #expect(d.summary.name == "Peanut protein bar")
        #expect(d.summary.brand == "Corner Gym")
        #expect(d.summary.kcal == 500)
        #expect(d.summary.protein == 50)
        #expect(d.fiber == 7.5)
        #expect(d.sugar == nil, "left blank stays unknown, not zero")
        #expect(d.portions.map(\.label) == ["1 bar", "g", "oz"])
        let start = d.startingAmount()
        #expect(start.quantity == 1 && start.portion.label == "1 bar")
        #expect(d.nutrition(grams: start.portion.grams).kcal == 200, "one serving logs the label's numbers")
    }

    @Test func withoutASizeItIsLoggedByTheServing() throws {
        var f = Self.bar()
        f.servingAmount = nil
        f.servingLabel = ""
        let d = try #require(f.detail(sourceID: "custom:test"))
        #expect(d.summary.servingOnly)
        #expect(d.portions.map(\.label) == ["1 serving"], "no g or oz without a weight")
        #expect(d.nutrition(grams: d.portions[0].grams).kcal == 200)
    }

    @Test func caloriesComeFromMacrosWhenBlank() throws {
        var f = Self.bar()
        f.kcal = nil
        #expect(f.macroKcal == 231, "4 × 20 + 4 × 22 + 9 × 7")
        let d = try #require(f.detail(sourceID: "custom:test"))
        #expect(abs(d.nutrition(grams: 40).kcal - 231) < 0.001)
    }

    @Test func needsANameAndCalories() {
        var f = Self.bar()
        f.name = "   "
        #expect(!f.isValid)
        f = Self.bar()
        f.kcal = nil; f.protein = nil; f.carbs = nil; f.fat = nil
        #expect(!f.isValid)
        f.kcal = 0
        #expect(f.isValid, "zero-calorie drinks are fine")
        f.servingAmount = 0
        #expect(!f.isValid, "a serving can't weigh nothing")
    }

    @Test func editingRoundTripsTheLabel() throws {
        var f = Self.bar()
        f.servingUnit = .ml
        f.servingLabel = "1 bottle"
        f.servingAmount = 355
        f.kcal = 140
        f.sugar = 39
        let d = try #require(f.detail(sourceID: "custom:test"))
        #expect(d.portions.first?.label == "1 bottle (355 ml)")
        let back = CustomFood(d)
        #expect(back.servingLabel == "1 bottle")
        #expect(back.servingUnit == .ml)
        #expect(back.servingAmount == 355)
        #expect(back.kcal == 140)
        #expect(back.sugar == 39)
        #expect(back.sodium == 180)
        #expect(back.name == "Peanut protein bar")
    }

    @MainActor @Test func savedFoodIsFoundByBarcodeAndSearch() async throws {
        let container = try ModelContainer(for: LogEntry.self, UserFood.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        var f = Self.bar()
        f.barcode = Barcode.normalized("0 12345 67890 5")
        let saved = try #require(FoodLibrary.saveCustom(f, context: context))
        let id = saved.summary.sourceID
        #expect(CustomFood.isCustom(id))

        guard case .found(let scanned) = await BarcodeLookup.find("012345678905", context: context) else {
            Issue.record("scanning the barcode again should find the food"); return
        }
        #expect(scanned.summary.sourceID == id)
        #expect(await FoodLibrary.detail(sourceID: id, context: context)?.summary.kcal == 500)

        // Editing keeps the same food (and its barcode).
        var edited = CustomFood(saved, barcode: f.barcode)
        edited.kcal = 220
        FoodLibrary.saveCustom(edited, sourceID: id, context: context)
        #expect(try context.fetchCount(FetchDescriptor<UserFood>()) == 1)
        let copy = try #require(FoodLibrary.saved(sourceID: id, context: context))
        #expect(copy.kcal == 550)
        #expect(copy.barcode == f.barcode)

        let db = try #require(FoodDatabase.shared)
        let results = await db.search("protein bar", personal: [FoodSearch.Personal(summary: copy.detail.summary, usage: 0)])
        #expect(results.first?.sourceID == id, "your own food leads, even before you've logged it")
    }
}
