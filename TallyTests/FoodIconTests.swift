import Foundation
import UIKit
import Testing
@testable import Tally

/// The same golden names as scripts/food_icons.py, so the app and the coverage report pick the same icons.
struct FoodIconTests {
    static let goldenURL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "scripts/data/icon_golden.tsv")

    @Test func goldenNamesGetTheirIcons() throws {
        let rows = try String(contentsOf: Self.goldenURL, encoding: .utf8)
            .split(separator: "\n")
            .filter { !$0.hasPrefix("#") && !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            .map { $0.split(separator: "\t", omittingEmptySubsequences: false).map(String.init) }
        #expect(rows.count > 100)
        for r in rows {
            let category = r[1].trimmingCharacters(in: .whitespaces)
            let got = FoodIcons.key(name: r[0], category: category.isEmpty ? nil : category, restaurant: r[2] == "1")
            #expect(got == r[3], "\(r[0])")
        }
    }

    @Test func everyIconHasAnImage() {
        let rules = FoodIcons.rules
        var keys = Set(rules.byLastWord.values.flatMap { $0.map(\.icon) })
        keys.formUnion(rules.categories.values)
        keys.formUnion([FoodIcons.food, FoodIcons.quick])
        #expect(keys.count > 50)
        for key in keys {
            #expect(UIImage(named: "food.\(key)") != nil, "food.\(key)")
        }
    }

    @Test func quickAddsAndOldEntriesGetIcons() {
        let quick = LogEntry(date: .now, meal: .lunch, quickAdd: "Lunch", nutrition: .zero)
        #expect(quick.icon == FoodIcons.quick)
        let summary = FoodSummary(id: 0, sourceID: "test:egg", name: "Egg, whole, boiled", brand: nil, kind: "generic",
                                  source: "test", kcal: 155, protein: 13, carbs: 1, fat: 11, defaultPortion: nil)
        let food = FoodDetail(summary: summary, fiber: nil, sugar: nil, sodium: nil, portions: [.gram])
        let entry = LogEntry(date: .now, meal: .breakfast, food: food, quantity: 50, portion: .gram)
        #expect(entry.icon == "egg")
        // Logged before Tally kept the category: the name alone still finds it.
        entry.foodCategory = nil
        #expect(entry.icon == "egg")
        let unknown = FoodSummary(id: 0, sourceID: "menustat:1", name: "Silver 5", brand: "Jimmy John's",
                                  kind: "restaurant", source: "menustat", kcal: 1, protein: 0, carbs: 0, fat: 0,
                                  defaultPortion: nil)
        #expect(unknown.icon == FoodIcons.chain)
    }
}
