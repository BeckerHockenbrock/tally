import Foundation
import Testing
@testable import Tally

/// Usage read from the diary, and how your own foods rank in search.
struct FoodUsageTests {
    static let now = Date(timeIntervalSince1970: 1_800_000_000)

    static func use(_ id: String, daysAgo: Double, meal: Meal = .lunch, quantity: Double = 1, unit: String = "g")
        -> FoodUsage.Use {
        FoodUsage.Use(sourceID: id, date: now.addingTimeInterval(-daysAgo * 86_400), meal: meal, name: id,
                      brand: nil, quantity: quantity, unitLabel: unit, amountDescription: "", kcal: 100)
    }

    @Test func scoreRisesWithUseAndFadesWithAge() {
        let usage = FoodUsage([
            Self.use("today", daysAgo: 0),
            Self.use("often", daysAgo: 1), Self.use("often", daysAgo: 2), Self.use("often", daysAgo: 3),
            Self.use("old", daysAgo: 90),
            Self.use("ancient", daysAgo: 400),
        ], now: Self.now)
        #expect(abs(usage.score("today") - 0.632) < 0.01)
        #expect(usage.score("often") > 0.9)
        #expect(usage.score("old") < 0.15)
        #expect(usage.score("ancient") == 0, "outside the 180-day window")
        #expect(usage.score("never") == 0)
    }

    @Test func lastUseIsTheNewest() {
        let usage = FoodUsage([
            Self.use("egg", daysAgo: 5, quantity: 3, unit: "1 large (50 g)"),
            Self.use("egg", daysAgo: 1, quantity: 2, unit: "1 large (50 g)"),
            Self.use("egg", daysAgo: 9, quantity: 1, unit: "g"),
        ], now: Self.now)
        let last = try! #require(usage.last("egg"))
        #expect(last.quantity == 2)
        #expect(last.unitLabel == "1 large (50 g)")
    }

    @Test func recentsArePerMeal() {
        let usage = FoodUsage([
            Self.use("oatmeal", daysAgo: 1, meal: .breakfast), Self.use("oatmeal", daysAgo: 2, meal: .breakfast),
            Self.use("coffee", daysAgo: 0, meal: .breakfast),
            Self.use("burrito", daysAgo: 0, meal: .lunch),
            Self.use("chips", daysAgo: 3, meal: .snacks),
        ], now: Self.now)
        let usual = usage.recents(for: .breakfast).map(\.sourceID)
        #expect(usual == ["oatmeal", "coffee"], "most used at this meal first")
        let others = usage.recents(excluding: Set(usual)).map(\.sourceID)
        #expect(others == ["burrito", "chips"], "newest first, without the meal's own")
    }

    // MARK: Search

    static func personal(_ summary: FoodSummary, usage: Double) -> FoodSearch.Personal {
        FoodSearch.Personal(summary: summary, usage: usage)
    }

    @Test func loggedRestaurantItemComesFirst() async throws {
        let db = try #require(FoodDatabase.shared)
        let cfa = try #require(await db.search("cfa chicken sandwich").first { $0.name == "Chick-fil-A Chicken Sandwich" })
        let before = await db.search("chicken sandwich")
        #expect(before.first?.sourceID != cfa.sourceID, "chains stay out of generic searches")
        let after = await db.search("chicken sandwich", personal: [Self.personal(cfa, usage: 0.12)])
        #expect(after.first?.sourceID == cfa.sourceID)
        #expect(after.first?.personal == true)
        #expect(after.dropFirst().allSatisfy { !$0.personal })
    }

    @Test func yourFoodsMatchEveryWordAndJoinWithoutFTS() async throws {
        let db = try #require(FoodDatabase.shared)
        // A product only you have (an Open Food Facts scan): not in any database.
        let scanned = FoodSummary(id: 0, sourceID: "off:1234567890", name: "Zesty Lime Tortilla Chips",
                                  brand: "Corner Shop", kind: "branded", source: "off",
                                  kcal: 500, protein: 6, carbs: 60, fat: 25, defaultPortion: nil)
        let p = [Self.personal(scanned, usage: 0)]
        #expect(await db.search("tortilla chi", personal: p).first?.sourceID == scanned.sourceID, "prefix while typing")
        #expect(await db.search("corner shop chips", personal: p).first?.sourceID == scanned.sourceID, "brand words count")
        #expect(await !db.search("chips salsa", personal: p).contains { $0.sourceID == scanned.sourceID },
                "every word must match")
    }

    @Test func yourFoodsOrderByUsage() async throws {
        let db = try #require(FoodDatabase.shared)
        let eggs = await db.search("egg")
        let whole = try #require(eggs.first)
        let other = try #require(eggs.dropFirst().first { $0.name.lowercased().hasPrefix("egg") })
        let results = await db.search("egg", personal: [Self.personal(whole, usage: 0.1),
                                                        Self.personal(other, usage: 0.95)])
        #expect(results.prefix(2).map(\.sourceID) == [other.sourceID, whole.sourceID])
    }

    @Test func noPersonalFoodsLeavesRankingAlone() async throws {
        let db = try #require(FoodDatabase.shared)
        let plain = await db.search("greek yogurt").map(\.sourceID)
        let withEmpty = await db.search("greek yogurt", personal: []).map(\.sourceID)
        #expect(plain == withEmpty)
    }
}
