import Foundation
import Testing
@testable import Tally

/// Calories and macros are shown rounded the way nutrition labels round them, and totals add up what's shown.
struct LabelRoundingTests {
    @Test(arguments: [(148.0, 150.0), (137, 140), (155, 160), (52, 50), (50, 50), (47, 45), (42.4, 40), (12, 10),
                      (5, 5), (4.9, 0), (0, 0), (1234, 1230)])
    func caloriesRoundLikeLabels(_ kcal: Double, _ shown: Double) {
        #expect(Nutrition.labelKcal(kcal) == shown)
    }

    @Test func macrosToWholeGramsOthersKept() {
        var n = Nutrition(kcal: 148.2, protein: 12.6, carbs: 0.4, fat: 7.5, fiber: 2.35, sugar: nil, sodium: 104.7)
        n.micros = [Micronutrient.vitaminC.rawValue: 1.25]
        let r = n.labelRounded
        #expect(r.kcal == 150 && r.protein == 13 && r.carbs == 0 && r.fat == 8)
        #expect(r.fiber == 2.35 && r.sodium == 104.7 && r.amount(.vitaminC) == 1.25)
    }

    @Test func diaryRoundsFoodsButNotQuickAdds() {
        let summary = FoodSummary(id: 0, sourceID: "test", name: "Milk", brand: nil, kind: "branded", source: "test",
                                  kcal: 61.7, protein: 5.4, carbs: 2.5, fat: 3.3, defaultPortion: nil)
        let food = FoodDetail(summary: summary, fiber: nil, sugar: nil, sodium: nil, portions: [.gram], micros: [:])
        let milk = LogEntry(date: .now, meal: .breakfast, food: food, quantity: 240, portion: .gram)
        #expect(milk.kcal.rounded() == 148, "the stored number stays exact")
        #expect(milk.nutrition.kcal == 150)
        let quick = LogEntry(date: .now, meal: .breakfast, quickAdd: "Snack",
                             nutrition: Nutrition(kcal: 137, protein: 3, carbs: 20, fat: 5))
        #expect(quick.nutrition.kcal == 137, "quick adds are your own numbers")
        let total = [milk, quick].reduce(Nutrition.zero) { $0 + $1.nutrition }
        #expect(total.kcal == 287, "totals add up the rows as shown")
    }
}
