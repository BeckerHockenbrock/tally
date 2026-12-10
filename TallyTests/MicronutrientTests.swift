import Foundation
import SwiftData
import Testing
@testable import Tally

/// Vitamins, minerals and caffeine: read from core.sqlite's `nutrient` table, scaled with the amount, and
/// stored on what you log.
struct MicronutrientTests {
    static let blackCoffee = "fndds:2710375"  // "Coffee, black": 40 mg caffeine per 100 g

    @Test func scalesWithAmount() {
        let summary = FoodSummary(id: 0, sourceID: "test", name: "Test", brand: nil, kind: "generic", source: "test",
                                  kcal: 100, protein: 1, carbs: 1, fat: 1, defaultPortion: nil)
        let food = FoodDetail(summary: summary, fiber: nil, sugar: nil, sodium: nil, portions: [.gram],
                              micros: [Micronutrient.caffeine.rawValue: 40, Micronutrient.vitaminC.rawValue: 10])
        let n = food.nutrition(grams: 250)
        #expect(n.amount(.caffeine) == 100)
        #expect(n.amount(.vitaminC) == 25)
        #expect(n.amount(.iron) == nil, "no data stays unknown, not zero")
    }

    @Test func sumsMergeAndAverage() {
        var a = Nutrition.zero, b = Nutrition.zero
        a.micros = [Micronutrient.caffeine.rawValue: 95, Micronutrient.iron.rawValue: 2]
        b.micros = [Micronutrient.caffeine.rawValue: 5]
        let sum = a + b
        #expect(sum.amount(.caffeine) == 100)
        #expect(sum.amount(.iron) == 2)
        #expect(sum.divided(by: 2).amount(.caffeine) == 50)
    }

    @Test func coffeeHasCaffeineInCoreDatabase() async throws {
        let db = try FoodDatabase()
        let coffee = try #require(await db.detail(sourceID: Self.blackCoffee))
        let caffeine = try #require(coffee.micros[Micronutrient.caffeine.rawValue])
        #expect(caffeine == 40)
        let cup = try #require(coffee.portions.first)
        let perCup = try #require(coffee.nutrition(grams: cup.grams).amount(.caffeine))
        #expect((80...120).contains(perCup), "a cup of black coffee is about 95 mg")
    }

    @Test func fnddsFoodsHaveVitaminE() async throws {
        // FNDDS files alpha-tocopherol under a legacy number core.sqlite stored as id 2041 (see FoodDatabase).
        let db = try FoodDatabase()
        let almonds = try #require(await db.search("almonds").first { $0.source == "fndds" })
        let detail = try #require(await db.detail(sourceID: almonds.sourceID))
        #expect(detail.micros[Micronutrient.vitaminE.rawValue] ?? 0 > 20, "almonds: about 25 mg per 100 g")
        #expect(detail.micros[2041] == nil)
    }

    /// scripts/data/caffeine.csv: chain drinks get the chain's published caffeine for their size.
    @Test func starbucksGrandeHasPublishedCaffeine() async throws {
        let db = try FoodDatabase()
        let pike = try #require(await db.detail(sourceID: "menustat:23445"))  // Pike Place Roast, Grande
        #expect(pike.summary.name == "Pike Place Roast, Grande")
        let serving = try #require(pike.portions.first)
        let mg = try #require(pike.nutrition(grams: serving.grams).amount(.caffeine))
        #expect(abs(mg - 310) < 1)
    }

    /// Fountain sodas at any chain (scripts/data/caffeine.csv, brand *): regular sodas follow the chain's own calories,
    /// so a cup it counts as part ice gets less; diet sodas follow the cup size.
    @Test func fountainSodasHaveCaffeine() async throws {
        let db = try FoodDatabase()
        func mg(_ sourceID: String) async throws -> Double {
            let food = try #require(await db.detail(sourceID: sourceID))
            let serving = try #require(food.portions.first)
            return try #require(food.nutrition(grams: serving.grams).amount(.caffeine))
        }
        #expect(abs(try await mg("menustat:18455") - 38 * 250 / 150) < 1)  // KFC Pepsi 20 fl oz, 250 kcal, no ice
        #expect(abs(try await mg("menustat:80342") - 34) < 1)  // Auntie Anne's 16 oz Coke: 140 kcal, 12 oz of soda
        #expect(abs(try await mg("menustat:17338") - 34 * 16 / 12) < 1)  // IHOP Coke Zero 16 fl oz
        #expect(abs(try await mg("chain:starbucks/pink-drink-grande") - 45) < 1)
    }

    /// Coffee-shop drinks: a chain's own figures by size where they exist, USDA's average for that kind of drink
    /// where they don't, and a real 0 for herbal tea.
    @Test func coffeeShopDrinksHaveCaffeine() async throws {
        let db = try FoodDatabase()
        func mg(_ sourceID: String) async throws -> Double {
            let food = try #require(await db.detail(sourceID: sourceID))
            let serving = try #require(food.portions.first)
            return try #require(food.nutrition(grams: serving.grams).amount(.caffeine))
        }
        #expect(abs(try await mg("menustat:27258") - 210) < 1)  // Dunkin' medium hot coffee
        #expect(abs(try await mg("menustat:19334") - 142) < 1)  // McCafe medium latte
        #expect((170...200).contains(try await mg("menustat:160835")))  // Wawa 16 oz coffee: USDA brewed, 40 mg/100 g
        #expect(try await mg("menustat:159673") == 0)  // Starbucks herbal tea
    }

    /// Monster's first portion is the 16 fl oz can people buy (scripts/data/food_overrides.csv), about 160 mg.
    @Test func monsterDefaultsToSixteenOunceCan() async throws {
        let db = try FoodDatabase()
        let monster = try #require(await db.detail(sourceID: "fndds:2710747"))
        let can = try #require(monster.portions.first)
        #expect(can.label == "1 can or bottle (16 fl oz)")
        let mg = try #require(monster.nutrition(grams: can.grams).amount(.caffeine))
        #expect((150...175).contains(mg))
    }

    /// SR Legacy leaves caffeine and vitamin D out for foods that can't have them; the build fills a real 0 there,
    /// and nowhere it isn't certain.
    @Test func knownZerosOnlyWhereCertain() async throws {
        let db = try FoodDatabase()
        let apple = try #require(await db.detail(sourceID: "sr:168202"))  // Apples, raw, golden delicious
        #expect(apple.micros[Micronutrient.caffeine.rawValue] == 0)
        #expect(apple.micros[Micronutrient.vitaminD.rawValue] == 0)
        let mushrooms = try #require(await db.detail(sourceID: "sr:169251"))  // white mushrooms have real vitamin D
        #expect(mushrooms.micros[Micronutrient.vitaminD.rawValue] ?? 0 > 0)
    }

    @Test func orangeHasVitaminC() async throws {
        let db = try FoodDatabase()
        let orange = try #require(await db.search("orange raw").first)
        let detail = try #require(await db.detail(sourceID: orange.sourceID))
        #expect(detail.micros[Micronutrient.vitaminC.rawValue] ?? 0 > 30)
    }

    @MainActor
    @Test func storedOnLogEntryAndSavedMeal() throws {
        let container = try ModelContainer(for: LogEntry.self, UserFood.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let summary = FoodSummary(id: 0, sourceID: "test", name: "Espresso", brand: nil, kind: "generic",
                                  source: "test", kcal: 9, protein: 0, carbs: 2, fat: 0, defaultPortion: nil)
        let food = FoodDetail(summary: summary, fiber: nil, sugar: nil, sodium: nil, portions: [.gram],
                              micros: [Micronutrient.caffeine.rawValue: 212])
        let entry = FoodLibrary.log(food, quantity: 30, portion: .gram, meal: .breakfast, day: .now, context: context)
        #expect(abs((entry.nutrition.amount(.caffeine) ?? 0) - 63.6) < 0.01)
        #expect(FoodLibrary.saved(sourceID: "test", context: context)?.detail.micros == food.micros)

        let item = SavedMeal.Item(entry)
        let data = try JSONEncoder().encode([item])
        let decoded = try JSONDecoder().decode([SavedMeal.Item].self, from: data)
        #expect(decoded.first?.nutrition.amount(.caffeine) == entry.nutrition.amount(.caffeine))
    }

    @Test func oldSavedMealItemsDecodeWithoutMicros() throws {
        let json = #"[{"name":"Toast","quantity":1,"unitLabel":"1 slice","grams":30,"kcal":80,"protein":3,"carbs":15,"fat":1}]"#
        let items = try JSONDecoder().decode([SavedMeal.Item].self, from: Data(json.utf8))
        #expect(items.first?.nutrition.micros.isEmpty == true)
    }

    @Test func coverageLabels() {
        let coffee = [Micronutrient.caffeine.rawValue: 96.0, Micronutrient.vitaminD.rawValue: 0]
        let oldFood = [Micronutrient.caffeine.rawValue: 0.0]  // an SR food with no vitamin D number
        let quickAdd: [Int: Double] = [:]
        let c = MicronutrientCoverage([coffee, oldFood, quickAdd])
        #expect(c.label(.caffeine) == "Data for 2 of 3 foods")
        #expect(c.label(.vitaminD) == "Data for 1 of 3 foods", "a 0 is data; a missing number isn't")
        #expect(c.label(.iron) == "No data for today's foods")
        #expect(MicronutrientCoverage([coffee]).label(.caffeine) == nil, "every food has a number")
        #expect(MicronutrientCoverage([quickAdd]).label(.iron) == "No data for today's food")
        #expect(MicronutrientCoverage().label(.iron) == nil, "nothing logged")
    }

    @Test func customFoodCaffeine() throws {
        var f = CustomFood()
        f.name = "Energy drink"
        f.servingLabel = "1 can"
        f.servingAmount = 250
        f.servingUnit = .ml
        f.kcal = 110
        f.caffeine = 80
        let d = try #require(f.detail(sourceID: "custom:test"))
        #expect(abs((d.nutrition(grams: 250).amount(.caffeine) ?? 0) - 80) < 0.01)
        #expect(CustomFood(d).caffeine == 80, "comes back for editing, rounded to 0.1")
    }
}
