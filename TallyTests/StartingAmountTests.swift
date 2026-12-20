import Foundation
import Testing
@testable import Tally

/// Editing an entry whose unit a data refresh renamed keeps the amount you logged.
struct StartingAmountTests {
    private func food(_ portions: [Portion], servingOnly: Bool = false) -> FoodDetail {
        var summary = FoodSummary(id: 0, sourceID: "test", name: "Milk", brand: nil, kind: "branded", source: "test",
                                  kcal: 62, protein: 5, carbs: 2.5, fat: 3.3, defaultPortion: portions.first)
        summary.servingOnly = servingOnly
        return FoodDetail(summary: summary, fiber: nil, sugar: nil, sodium: nil, portions: portions, micros: [:])
    }

    private let cup = Portion(label: "1 cup (240 ml)", grams: 240)

    @Test func keptUnitWins() {
        let start = food([cup, .gram, .ounce]).startingAmount(quantity: 2, unit: "1 cup (240 ml)", grams: 480)
        #expect(start.quantity == 2 && start.portion == cup)
    }

    @Test func renamedUnitOfSameSizeKeepsQuantity() {
        // Logged as 2 × "1 serving" (240 g each); the refreshed product calls it "1 cup (240 ml)".
        let start = food([cup, .gram, .ounce]).startingAmount(quantity: 2, unit: "1 serving", grams: 480)
        #expect(start.quantity == 2 && start.portion == cup)
    }

    @Test func renamedUnitOfOtherSizeKeepsGrams() {
        let start = food([cup, .gram, .ounce]).startingAmount(quantity: 1, unit: "1 bottle", grams: 340)
        #expect(start.quantity == 340 && start.portion == .gram)
    }

    @Test func servingOnlyFoodKeepsServings() {
        let serving = Portion(label: "1 sandwich", grams: 100)
        let start = food([serving], servingOnly: true).startingAmount(quantity: 1, unit: "1 burger", grams: 150)
        #expect(start.quantity == 1.5 && start.portion == serving)
    }

    @Test func withoutGramsFallsBackToFirstPortion() {
        let start = food([cup, .gram, .ounce]).startingAmount(quantity: 3, unit: "1 bottle")
        #expect(start.quantity == 1 && start.portion == cup)
    }
}
