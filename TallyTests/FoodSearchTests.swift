import Foundation
import Testing
@testable import Tally

/// Runs the same golden queries as scripts/eval_search.py against the bundled core.sqlite.
struct FoodSearchTests {
    /// scripts/data/search_golden.tsv, read straight from the repo (the simulator can see the Mac's disk).
    static let goldenURL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "scripts/data/search_golden.tsv")

    static func golden(_ url: URL = goldenURL) throws -> [(query: String, pattern: String)] {
        try String(contentsOf: url, encoding: .utf8)
            .split(separator: "\n")
            .filter { !$0.hasPrefix("#") && !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            .map { line in
                let parts = line.split(separator: "\t", omittingEmptySubsequences: false)
                return (String(parts[0]), String(parts[1]))
            }
    }

    @Test func goldenQueriesHitTop3() async throws {
        let db = try FoodDatabase()  // core.sqlite only, whether or not a branded pack is installed
        let cases = try Self.golden()
        #expect(cases.count > 100)
        var top1 = 0, top3 = 0
        var failures: [String] = []
        let clock = ContinuousClock()
        var slowest = Duration.zero
        for (query, pattern) in cases {
            let regex = try Regex(pattern).ignoresCase()
            var results: [FoodSummary] = []
            let elapsed = await clock.measure { results = await db.search(query) }
            slowest = max(slowest, elapsed)
            let names = results.prefix(3).map(\.name)
            if let hit = names.firstIndex(where: { $0.contains(regex) }) {
                top3 += 1
                if hit == 0 { top1 += 1 }
            } else {
                failures.append("\(query) → \(names)")
            }
        }
        let rate = Double(top3) / Double(cases.count)
        print("Swift golden: \(cases.count) queries · top-1 \(top1) · top-3 \(top3) · slowest \(slowest)")
        #expect(rate >= 0.9, "top-3 \(rate). Failures:\n\(failures.joined(separator: "\n"))")
        #expect(failures.isEmpty, "\(failures.joined(separator: "\n"))")
    }

    /// Every row of scripts/data/verified_foods.csv is verified in the bundled core.sqlite (the build fails
    /// otherwise), and a food with cooking fat added that isn't in the list is not.
    @Test func verifiedFoodsCarryTheCheckMark() throws {
        let db = try FoodDatabase()
        let csv = try String(contentsOf: Self.goldenURL.deletingLastPathComponent().appending(path: "verified_foods.csv"),
                             encoding: .utf8)
        let listed = csv.split(separator: "\n").dropFirst().filter { !$0.hasPrefix("#") }
            .map { String($0.split(separator: ",", maxSplits: 1)[0]) }
            .filter { $0 != "source_id" }
        #expect(listed.count > 80)
        #expect(Set(listed).isSubset(of: db.verifiedSourceIDs))
        #expect(db.verifiedSourceIDs.contains("fndds:2705956"))   // Chicken breast, roasted or grilled, no skin
        #expect(!db.verifiedSourceIDs.contains("fndds:2706286"))  // Salmon, baked or broiled (fat added)
        #expect(db.verifiedSourceIDs.contains { $0.hasPrefix("chain:") })  // 2026 items from chains' own guides
        #expect(!db.verifiedSourceIDs.contains { $0.hasPrefix("menustat:") })  // 2018 MenuStat: never
    }

    @Test func tokensMatchPython() {
        #expect(FoodSearch.tokens("McDonald's Big-Mac 2%") == ["mcdonalds", "big", "mac", "2%"])
        #expect(FoodSearch.singular("strawberries") == "strawberry")
        #expect(FoodSearch.singular("tomatoes") == "tomato")
        #expect(FoodSearch.singular("glass") == "glass")
    }

    @Test func queryWordsDropFillers() {
        #expect(FoodSearch.queryWords("mac and cheese") == ["mac", "cheese"])
        #expect(FoodSearch.queryWords("and") == ["and"])
        #expect(FoodSearch.wordMatch("burger", "cheeseburger", isPrefix: false) == 0.5)
        #expect(FoodSearch.wordMatch("bun", "hamburger", isPrefix: false) == 0)
    }

    @Test func restaurantItemIsServingOnly() async throws {
        let db = try #require(FoodDatabase.shared)
        let results = await db.search("big mac")
        let bigMac = try #require(results.first { $0.brand == "McDonald's" && $0.name == "Big Mac" })
        #expect(bigMac.servingOnly)
        let detail = try #require(await db.detail(sourceID: bigMac.sourceID))
        #expect(!detail.portions.contains(.gram), "no weight on McDonald's page, so no g/oz")
        #expect(detail.portions.count == 1)
        #expect(abs(detail.nutrition(grams: detail.portions[0].grams).kcal - 580) < 1)
        #expect(detail.dataYear == 2026)
        #expect(bigMac.verified, "copied from McDonald's own current page")
    }

    /// A hand-written nickname (verified_foods.csv, food_overrides.csv) that is the whole query ranks the food as
    /// if it were its name; a synonyms.tsv word ("muffin" for English muffin) doesn't.
    @Test func handWrittenNicknameCountsAsName() async throws {
        let db = try FoodDatabase()
        #expect(await db.search("canned tomatoes").first?.name == "Tomatoes, canned, diced")
        #expect(await db.search("burger").first?.name == "Hamburger, fast food, plain")
        #expect(await db.search("muffin").first?.name.hasPrefix("Muffin") == true)
    }

    /// An FNDDS "not further specified" food with exactly another food's numbers is left out of search ("Rice,
    /// cooked" is "Rice, white, cooked, no added fat"), but still opens for entries that logged it.
    @Test func duplicateFoodsAreLeftOutOfSearchButStillOpen() async throws {
        let db = try FoodDatabase()
        #expect(await !db.search("rice cooked").contains { $0.sourceID == "fndds:2708402" })
        #expect(await db.detail(sourceID: "fndds:2708402") != nil)
    }

    /// Rows show an amount people eat: a cup of berries, a tablespoon of oil, a regular slice of bread, a slice of
    /// coffee cake (not the whole cake), a cup of lettuce (not the head).
    @Test func rowsShowARealPortion() async throws {
        let db = try FoodDatabase()
        #expect(await db.search("blueberries").first?.defaultPortion?.label == "1 cup")
        #expect(await db.search("olive oil").first?.defaultPortion?.label == "1 tablespoon")
        #expect(await db.search("white bread").first?.defaultPortion?.label == "1 medium or regular slice")
        #expect(await db.search("orange juice").first?.defaultPortion?.label == "1 cup")
        #expect(await db.search("coffee cake").first?.defaultPortion?.label == "1 slice")
        #expect(await db.search("lettuce").first?.defaultPortion?.label == "1 cup")
    }

    /// A search whose task was cancelled (a newer keystroke replaced it) stops instead of running to the end, so
    /// it doesn't hold up the newest one.
    @Test func cancelledSearchStops() async throws {
        let db = try FoodDatabase()
        let search = Task { () async -> Int in
            while !Task.isCancelled { await Task.yield() }
            return await db.search("chicken").count
        }
        search.cancel()
        #expect(await search.value == 0)
        #expect(await !db.search("chicken").isEmpty, "the next search runs normally")
    }

    @Test func chainNicknameCountsAsChain() async throws {
        let db = try #require(FoodDatabase.shared)
        let top = try #require(await db.search("cfa sandwich").first)
        #expect(top.brand == "Chick-fil-A")
    }

    @Test func detailHasPortionsAndScales() async throws {
        let db = try #require(FoodDatabase.shared)
        let egg = try #require(await db.search("egg").first)
        let detail = try #require(await db.detail(sourceID: egg.sourceID))
        #expect(detail.portions.contains(.gram))
        #expect(detail.portions.count > 2)
        let n = detail.nutrition(grams: 200)
        #expect(abs(n.kcal - egg.kcal * 2) < 0.001)
    }
}
