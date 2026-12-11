import Foundation
import SwiftData
import Testing
@testable import Tally

/// The Nutrients card's picks and the Nutrients screen's 7-day average.
struct NutrientSummaryTests {
    private func nutrition(_ micros: [Micronutrient: Double]) -> Nutrition {
        var n = Nutrition(kcal: 500, protein: 20, carbs: 50, fat: 20)
        n.micros = Dictionary(uniqueKeysWithValues: micros.map { ($0.key.rawValue, $0.value) })
        return n
    }

    @Test func lowestFirstAndOnlyNutrientsWithData() {
        // Vitamin D 2 of 20 µg (10%), potassium 2350 of 4700 mg (50%), vitamin C 90 of 90 mg (100%).
        let total = nutrition([.vitaminD: 2, .potassium: 2350, .vitaminC: 90])
        let coverage = MicronutrientCoverage([total.micros])
        let picks = NutrientSummary.highlights(total, coverage: coverage, caffeineLimit: 400)
        #expect(picks.map(\.nutrient) == [.vitaminD, .potassium], "met targets and nutrients without data are left out")
        #expect(picks.first?.percent == "10%")
    }

    @Test func limitsGoneOverComeFirst() {
        let total = nutrition([.vitaminD: 2, .iron: 1, .calcium: 100, .saturatedFat: 30, .caffeine: 500,
                               .cholesterol: 100])
        let coverage = MicronutrientCoverage([total.micros])
        let picks = NutrientSummary.highlights(total, coverage: coverage, caffeineLimit: 400)
        // Saturated fat 150% beats caffeine 125%; cholesterol 33% is under its limit, so it isn't shown.
        #expect(picks.map(\.nutrient) == [.saturatedFat, .caffeine, .iron])
        #expect(picks[0].isOver && picks[1].isOver && !picks[2].isOver)
    }

    @Test func noDataNoHighlights() {
        let total = nutrition([:])
        let coverage = MicronutrientCoverage([[:], [:]])
        #expect(NutrientSummary.highlights(total, coverage: coverage, caffeineLimit: 400).isEmpty)
    }

    @Test func averagesOnlyDaysWithFood() {
        let cal = Calendar.current
        let today = cal.startOfDay(for: .now).addingTimeInterval(12 * 3600)
        let threeDaysAgo = cal.date(byAdding: .day, value: -3, to: today)!
        let entries = [
            LogEntry(date: today, meal: .lunch, quickAdd: "A", nutrition: nutrition([.vitaminC: 60])),
            LogEntry(date: today, meal: .dinner, quickAdd: "B", nutrition: nutrition([.vitaminC: 40])),
            LogEntry(date: threeDaysAgo, meal: .lunch, quickAdd: "C", nutrition: nutrition([.vitaminC: 20])),
        ]
        let (average, days) = NutrientSummary.dailyAverage(entries)
        #expect(days == 2, "the empty days in between don't count")
        #expect(average.amount(.vitaminC) == 60)
        #expect(average.kcal == 750)
    }
}
