import Foundation
import Testing
@testable import Tally

/// Open Food Facts search results are cleaned up before they're shown (no network: a saved response).
struct OnlineSearchTests {
    static let response = #"""
    {"hits": [
      {"code": "8000500167113", "product_name": "Kinder Bueno", "brands": ["xx:kinder"], "serving_size": "1 bar (21.5 g)",
       "serving_quantity": 21.5,
       "nutriments": {"energy-kcal_100g": 572, "proteins_100g": 8.6, "carbohydrates_100g": 49.5, "fat_100g": 37.3}},
      {"code": "8000500167114", "product_name": "kinder bueno", "brands": "Ferrero, Kinder",
       "nutriments": {"energy-kcal_100g": 570, "proteins_100g": 8.7, "carbohydrates_100g": 49.0, "fat_100g": 37.0}},
      {"code": "8000500167115", "product_name": "Kinder bueno", "brands": ["xx:Kinder"],
       "nutriments": {"energy-kcal_100g": 122, "proteins_100g": 8.6, "carbohydrates_100g": 49.5, "fat_100g": 37.3}},
      {"code": "8000500167116", "product_name": "Kinder Bueno White", "brands": ["xx:Kinder"],
       "nutriments": {"energy-kcal_100g": "571", "proteins_100g": "8,8", "carbohydrates_100g": 49.2, "fat_100g": 37.0}},
      {"code": "8000500167117", "product_name": "Kinder Joy", "brands": ["xx:Kinder"],
       "nutriments": {"energy-kcal_100g": 560, "proteins_100g": 9, "carbohydrates_100g": 50, "fat_100g": 36}},
      {"code": "8000500167118", "product_name": "Kinder Bueno Mini",
       "nutriments": {"energy-kcal_100g": 570}}
    ]}
    """#

    @Test func searchResultsAreCleanedUp() throws {
        let foods = try OpenFoodFacts.results(Data(Self.response.utf8), words: ["kinder", "bueno"], limit: 25)
        #expect(foods.map(\.summary.name) == ["Kinder Bueno", "Kinder Bueno White"],
                "same product twice, calories that don't add up, a missing word and no macros are all left out")
        let bueno = try #require(foods.first)
        #expect(bueno.summary.sourceID == "off:8000500167113")
        #expect(bueno.summary.brand == "Kinder")
        #expect(bueno.summary.defaultPortion == Portion(label: "1 bar (21.5 g)", grams: 21.5))
        #expect(foods[1].summary.protein == 8.8, "numbers sent as strings with a decimal comma")
    }
}
