import Foundation
import SwiftData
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

    @Test func quickAddIsLoggedButNotAFood() {
        let entry = LogEntry(date: Self.now, meal: .dinner, quickAdd: "Restaurant dinner",
                             nutrition: Nutrition(kcal: 900, protein: 40, carbs: 80, fat: 45))
        #expect(entry.isQuickAdd)
        #expect(entry.kcal == 900 && entry.fat == 45)
        #expect(entry.amountDescription == "Quick add")
        #expect(entry.use == nil, "no food behind it, so it stays out of recents and ranking")
        entry.updateQuickAdd(name: "Pizza", nutrition: Nutrition(kcal: 600, protein: 25, carbs: 70, fat: 22),
                             meal: .lunch)
        #expect(entry.name == "Pizza" && entry.kcal == 600 && entry.meal == .lunch && entry.isQuickAdd)
    }

    @Test func recentsLeaveOutFavorites() {
        let usage = FoodUsage([
            Self.use("oatmeal", daysAgo: 1, meal: .breakfast), Self.use("coffee", daysAgo: 0, meal: .breakfast),
            Self.use("burrito", daysAgo: 0, meal: .lunch),
        ], now: Self.now)
        #expect(usage.recents(for: .breakfast, excluding: ["coffee"]).map(\.sourceID) == ["oatmeal"])
        #expect(usage.recents(excluding: ["coffee", "burrito"]).map(\.sourceID) == ["oatmeal"])
    }

    // MARK: Favorites

    @MainActor @Test func starringKeepsACopyAndUnstarringKeepsIt() async throws {
        let container = try ModelContainer(for: LogEntry.self, UserFood.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let db = try #require(FoodDatabase.shared)
        let egg = try #require(await db.search("egg").first)
        let detail = try #require(await db.detail(sourceID: egg.sourceID))

        #expect(!FoodLibrary.isFavorite(sourceID: egg.sourceID, context: context))
        FoodLibrary.setFavorite(detail, true, context: context)
        #expect(FoodLibrary.isFavorite(sourceID: egg.sourceID, context: context))
        let saved = try #require(FoodLibrary.saved(sourceID: egg.sourceID, context: context))
        #expect(saved.detail.summary.name == egg.name, "opens without its database")

        FoodLibrary.setFavorite(detail, false, context: context)
        #expect(!FoodLibrary.isFavorite(sourceID: egg.sourceID, context: context))
        #expect(try context.fetchCount(FetchDescriptor<UserFood>()) == 1, "one copy, not a second one")
    }

    @Test func favoriteLeadsYourFoods() async throws {
        let db = try #require(FoodDatabase.shared)
        let yogurts = await db.search("greek yogurt")
        let logged = try #require(yogurts.first)
        let starred = try #require(yogurts.dropFirst(3).first)
        // AddFoodView passes favorites with usage 1, ahead of a food logged once today (~0.63).
        let results = await db.search("greek yogurt", personal: [Self.personal(logged, usage: 0.63),
                                                                 Self.personal(starred, usage: 1)])
        #expect(results.prefix(2).map(\.sourceID) == [starred.sourceID, logged.sourceID])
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

    @Test func wholeWordMatchBeatsHeavierUsedPartialMatch() async throws {
        let db = try #require(FoodDatabase.shared)
        let egg = try #require(await db.search("egg").first)
        let eggplant = try #require(await db.search("eggplant parmesan").first)
        // You eat eggplant parmesan all the time, eggs once: typing "egg" still means eggs first.
        let results = await db.search("egg", personal: [Self.personal(eggplant, usage: 0.95),
                                                        Self.personal(egg, usage: 0.1)])
        #expect(results.prefix(2).map(\.sourceID) == [egg.sourceID, eggplant.sourceID])
    }

    @Test func noPersonalFoodsLeavesRankingAlone() async throws {
        let db = try #require(FoodDatabase.shared)
        let plain = await db.search("greek yogurt").map(\.sourceID)
        let withEmpty = await db.search("greek yogurt", personal: []).map(\.sourceID)
        #expect(plain == withEmpty)
    }

    /// Two barcodes for one product (package sizes) show once in History; other brands of it don't merge.
    @Test func historyShowsEachNamedFoodOnce() {
        func milk(_ id: String, _ brand: String?) -> FoodUsage.Use {
            FoodUsage.Use(sourceID: id, date: Self.now, meal: .lunch, name: "Whole Ultra-Filtered Milk", brand: brand,
                          quantity: 1, unitLabel: "1 serving", amountDescription: "1 serving", kcal: 150)
        }
        let uses = [milk("branded:1", "Fairlife"), milk("branded:2", "fairlife "), milk("branded:3", "Other"),
                    Self.use("fndds:1", daysAgo: 0)]
        #expect(FoodUsage.distinctByName(uses).map(\.sourceID) == ["branded:1", "branded:3", "fndds:1"])
    }
}
