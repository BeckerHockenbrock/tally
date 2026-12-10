import Foundation
import Testing
@testable import Tally

/// Barcode lookups through Open Food Facts carry vitamins, minerals and caffeine (no network: saved responses).
struct OpenFoodFactsMicroTests {
    /// Open Food Facts gives every `_100g` nutrient in grams, numbers sometimes as strings.
    static let product = #"""
    {"status": 1, "product": {"code": "5000112548167", "product_name": "Energy Drink", "brands": "Zap",
     "nutriments": {"energy-kcal_100g": 450, "proteins_100g": 10, "carbohydrates_100g": 60, "fat_100g": 20,
       "saturated-fat_100g": 8.5, "cholesterol_100g": 0.03, "calcium_100g": "0,12", "iron_100g": 0.0021,
       "magnesium_100g": 0.05, "phosphorus_100g": 0.2, "potassium_100g": 0.35, "zinc_100g": 0.0011,
       "vitamin-c_100g": 0.06, "vitamin-d_100g": 0.0000025, "caffeine_100g": 0.032}}}
    """#

    static func detail(_ json: String) throws -> FoodDetail {
        try #require(OpenFoodFacts.product(Data(json.utf8), code: "5000112548167"))
    }

    @Test func gramsAreConvertedToEachNutrientsUnit() throws {
        let food = try Self.detail(Self.product)
        let expected: [Micronutrient: Double] = [
            .saturatedFat: 8.5, .cholesterol: 30, .calcium: 120, .iron: 2.1, .magnesium: 50, .phosphorus: 200,
            .potassium: 350, .zinc: 1.1, .vitaminC: 60, .vitaminD: 2.5, .caffeine: 32,
        ]
        #expect(Set(food.micros.keys) == Set(expected.keys.map(\.rawValue)))
        for (nutrient, amount) in expected {
            let got = try #require(food.micros[nutrient.rawValue], "\(nutrient.name)")
            #expect(abs(got - amount) < 1e-9 * max(1, amount), "\(nutrient.name): \(got) \(nutrient.unit)")
        }
        // Per 100 g like the rest, so a 250 g can scales them.
        #expect(abs((food.nutrition(grams: 250).micros[Micronutrient.caffeine.rawValue] ?? 0) - 80) < 1e-9)
    }

    @Test func valuesAboveTheCeilingAreDropped() throws {
        // Caffeine typed as mg in a grams field (32 g = 32000 mg), iron 1000× too much, and saturated fat above
        // total fat. Calcium is fine and stays.
        let json = #"""
        {"status": 1, "product": {"product_name": "Typo Bar",
         "nutriments": {"energy-kcal_100g": 450, "proteins_100g": 10, "carbohydrates_100g": 60, "fat_100g": 20,
           "saturated-fat_100g": 35, "caffeine_100g": 32, "iron_100g": 2.1, "calcium_100g": 0.12,
           "zinc_100g": -0.001}}}
        """#
        let food = try Self.detail(json)
        #expect(food.micros == [Micronutrient.calcium.rawValue: 120])
    }

    @Test func ceilingsKeepRichFoods() {
        // The richest real foods per 100 g stay: instant coffee, cod liver oil, dried thyme.
        let rich: [Int: Double] = [
            Micronutrient.caffeine.rawValue: 3142, Micronutrient.vitaminD.rawValue: 250,
            Micronutrient.iron.rawValue: 124, Micronutrient.vitaminA.rawValue: 30000,
        ]
        #expect(Micronutrient.plausible(rich) == rich)
        #expect(Micronutrient.plausible([Micronutrient.caffeine.rawValue: 4001, 9999: 1,
                                         Micronutrient.zinc.rawValue: .nan]).isEmpty)
        for nutrient in Micronutrient.allCases {
            #expect(nutrient.ceilingPer100g > 0, "\(nutrient.name)")
        }
    }

    @Test func productWithoutMicrosHasEmptyMicros() throws {
        let json = #"""
        {"status": 1, "product": {"product_name": "Plain Rice", "brands": "Acme",
         "nutriments": {"energy-kcal_100g": 360, "proteins_100g": 7, "carbohydrates_100g": 79, "fat_100g": 0.6,
           "fiber_100g": 1.3, "sodium_100g": 0.005}}}
        """#
        let food = try Self.detail(json)
        #expect(food.micros.isEmpty, "missing keys stay unknown, never 0")
        #expect(food.sodium == 5)
    }

    @Test func searchResultsCarryMicrosToo() throws {
        let json = #"""
        {"hits": [{"code": "5000112548167", "product_name": "Cola Zero", "brands": ["xx:Fizz"],
          "nutriments": {"energy-kcal_100g": 0.3, "proteins_100g": 0, "carbohydrates_100g": 0, "fat_100g": 0,
            "caffeine_100g": 0.0096}}]}
        """#
        let food = try #require(try OpenFoodFacts.results(Data(json.utf8), words: ["cola"], limit: 5).first)
        #expect(abs((food.micros[Micronutrient.caffeine.rawValue] ?? 0) - 9.6) < 1e-9)
    }
}
