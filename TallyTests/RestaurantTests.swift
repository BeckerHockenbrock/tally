import Foundation
import SwiftData
import Testing
@testable import Tally

/// Restaurants outside Tally's database: reading their menus and estimating their dishes. No network.
@MainActor
@Suite(.serialized)
final class RestaurantTests {
    let context: ModelContext
    let now = Date(timeIntervalSince1970: 1_796_000_000)
    let site = URL(string: "https://joes.example/menu")!

    init() throws {
        context = ModelContext(try ModelContainer(for: LogEntry.self, UserFood.self, SavedMeal.self, BodyEntry.self,
                                                  configurations: ModelConfiguration(isStoredInMemoryOnly: true)))
    }

    static let html = """
        <html><head><title>Joe&#39;s</title><style>.a{color:red}</style></head><body>
        <nav><a href="/">Home</a><a href="/menus/cocktails#top">Cocktail Menu</a><a href="/menus/dinner">Dinner</a>
        <a href="mailto:menu@joes.example">Email</a><a href="files/Lunch.pdf">Lunch</a></nav>
        <p>Our chef makes a carbonara so good that people drive in from three counties away just to try it every single weekend
        of the year, along with many other pastas, salads and desserts that change with the season and the weather and his mood.</p>
        <h3>SPAGHETTI CARBONARA ....... $24</h3><p>guanciale, egg yolk &amp; pecorino, black pepper</p>
        <h3>Caf&eacute; Burger</h3><p>two patties, cheddar, fries</p><span>$18.50</span>
        <img src="/img/spaghetti-carbonara_1.jpg" alt=""><img data-src="//cdn.example/x.jpg" alt="Cafe burger">
        <script type="application/ld+json">{"@type":"Menu","hasMenuSection":[{"@type":"MenuSection","hasMenuItem":
        [{"@type":"MenuItem","name":"Cioppino","description":"crab, clams, grilled bread"}]}]}</script>
        </body></html>
        """

    var visit: RestaurantVisit {
        RestaurantVisit(restaurant: Restaurant(name: "Joe's Trattoria", address: "1 Main St, Springfield", website: site),
                        pages: [RestaurantMenu.parse(Self.html, url: site)])
    }

    @Test func readsAPage() throws {
        let page = RestaurantMenu.parse(Self.html, url: site)
        // Dinner and lunch before drinks; no email.
        #expect(page.links.map(\.absoluteString) == ["https://joes.example/menus/dinner", "https://joes.example/files/Lunch.pdf",
                                                      "https://joes.example/menus/cocktails"])
        #expect(page.lines.contains("guanciale, egg yolk & pecorino, black pepper"))
        #expect(page.lines.contains("Café Burger"))
        #expect(!page.lines.contains { $0.contains("color:red") })
        #expect(page.images.map(\.url.absoluteString) == ["https://joes.example/img/spaghetti-carbonara_1.jpg", "https://cdn.example/x.jpg"])
    }

    @Test func findsTheDishOnTheMenu() throws {
        let pages = visit.pages
        // The menu's line, not the paragraph that mentions it.
        let carbonara = try #require(RestaurantMenu.dish("carbonara", in: pages))
        #expect(carbonara.name == "Spaghetti Carbonara")
        #expect(carbonara.text.contains("guanciale"))
        #expect(RestaurantMenu.dish("cafe burger", in: pages)?.name == "Café Burger")
        #expect(RestaurantMenu.dish("cioppino", in: pages)?.text.contains("clams") == true)
        #expect(RestaurantMenu.dish("pad thai", in: pages) == nil)
        #expect(RestaurantMenu.tidy("Fish & Chips — 19.95") == "Fish & Chips")
        let cafe = RestaurantMenu.parse("<li>MORNING BUN LATTE 6.95</li><li>CHAI LATTE 6.95</li><p>We bake morning buns.</p>", url: site)
        #expect(RestaurantMenu.dish("morning bun", in: [cafe])?.text.contains("LATTE") != true)
        #expect(RestaurantMenu.dish("chai latte", in: [cafe])?.name == "Chai Latte")
        #expect(RestaurantMenu.tidy("Oysters") == "Oysters")
    }

    @Test func mapsMustMeanTheSamePlace() {
        // Maps lists many sites by their old http address.
        #expect(RestaurantMenu.secure(URL(string: "http://nations.example"))?.absoluteString == "https://nations.example")
        #expect(RestaurantFinder.isNamed("Zuni Café", said: "zuni cafe"))
        #expect(RestaurantFinder.isNamed("Joe's Pizza", said: "joe's pizza in new york"))
        #expect(!RestaurantFinder.isNamed("Tony's Pizza", said: "joe's pizza"))
        #expect(RestaurantFinder.isNamed("Nation's Giant Hamburgers", said: "nations"))
        #expect(RestaurantFinder.isNamed("Nation's Giant Hamburgers", said: "nation's in san pablo"))
        #expect(!RestaurantFinder.starts("Irie Nation Restaurant", said: "nations restaurant"))
        #expect(!RestaurantFinder.isNamed("The House", said: "zuni cafe"))
    }

    @Test func estimatesFromSimilarDishes() throws {
        try #require(FoodDatabase.shared != nil)
        let similar = SimilarDishes.shared
        let carbonara = try #require(similar.estimate("Spaghetti Carbonara"))
        #expect((900...1800).contains(carbonara.kcal))
        #expect(abs(carbonara.protein * 4 + carbonara.carbs * 4 + carbonara.fat * 9 - carbonara.kcal) < carbonara.kcal * 0.15)
        #expect(carbonara.range.contains(carbonara.kcal))
        // Not a coffee cake, and nothing for what no restaurant there has.
        #expect(similar.estimate("coffee") == nil)
        #expect(similar.estimate("beer") == nil)
        #expect(similar.estimate("khao soi") == nil)
    }

    /// Published dishes, estimated without their own chain.
    @Test func estimatesAreCloseToPublishedNumbers() throws {
        let dishes = try #require(FoodDatabase.shared).sitDownDishes.filter { !$0.small && (250...2500).contains($0.kcal) }
        var errors: [Double] = [], inRange = 0
        for i in stride(from: 0, to: dishes.count, by: 7) {
            guard let e = SimilarDishes.shared.estimate(dishes[i].name, excluding: dishes[i].brand) else { continue }
            errors.append(abs(log(e.kcal / dishes[i].kcal)))
            if e.range.contains(dishes[i].kcal) { inRange += 1 }
        }
        let typical = exp(errors.sorted()[errors.count / 2])
        print("COACH estimates: \(errors.count) dishes, typically ×\(typical), \(inRange) in range")
        #expect(errors.count > 200)
        #expect(typical < 1.45)
        #expect(Double(inRange) / Double(errors.count) > 0.6)
    }

    func filled(_ text: String, find: @escaping @MainActor (String) async -> RestaurantVisit?) async -> MealResolver.Result {
        let spoken = MealParser.parse(text)
        let result = await MealResolver.resolve(spoken, context: context, now: now)
        return await RestaurantLookup.fill(result, spoken: spoken, limit: .seconds(20), find: find)
    }

    @Test func fillsInAnUnknownRestaurant() async throws {
        try #require(FoodDatabase.shared != nil)
        let visit = visit
        var visited: [String] = []
        let find: @MainActor (String) async -> RestaurantVisit? = { visited.append($0); return visit }
        let result = await filled("spaghetti carbonara from joe's trattoria", find: find)
        let food = try #require(result.found.first)
        #expect(visited == ["joe's trattoria"])
        #expect(food.name == "Spaghetti Carbonara")
        #expect(food.food.summary.brand == "Joe's Trattoria")
        #expect(!result.allClear)
        guard case .estimated(let source) = food.origin else { Issue.record("not estimated"); return }
        #expect(source.menu?.contains("guanciale") == true)
        #expect(source.note(for: food.name).hasPrefix("Found on Joe's Trattoria's menu. Estimated from"))
        #expect(IntentSpeech.confirm(result, meal: .dinner).contains("is an estimate, probably"))

        // Its amount can be changed before it's logged, and once logged it's yours: no second lookup.
        #expect(await FoodLibrary.detail(sourceID: food.food.summary.sourceID, context: context) != nil)
        FoodLibrary.log(food.food, quantity: 1, portion: food.portion, meal: .dinner, day: now, context: context, now: now)
        try context.save()
        let again = await filled("spaghetti carbonara from joe's trattoria", find: find)
        #expect(again.found.first?.food.summary.sourceID == food.food.summary.sourceID)
        #expect(visited.count == 1)
    }

    @Test func leavesChainsAndMeasuredFoodsAlone() async throws {
        try #require(FoodDatabase.shared != nil)
        var visited = 0
        let find: @MainActor (String) async -> RestaurantVisit? = { _ in visited += 1; return nil }
        _ = await filled("a Big Mac from McDonald's", find: find)
        #expect(visited == 0)
        let slices = await filled("2 slices of cheese pizza from joe's trattoria", find: find)
        #expect(slices.found.first?.origin == .noMenu("Joe's Trattoria"))
    }

    /// Groceries sold under a restaurant's name aren't its dishes.
    @Test func aRubIsntBrisket() async throws {
        try #require(FoodDatabase.shared != nil)
        func save(_ name: String) {
            let summary = FoodSummary(id: 0, sourceID: "branded:\(name)", name: name, brand: "Joe's Trattoria", kind: "branded", source: "branded",
                                      kcal: 100, protein: 1, carbs: 1, fat: 1, defaultPortion: Portion(label: "1 serving", grams: 50))
            FoodLibrary.remember(FoodDetail(summary: summary, fiber: nil, sugar: nil, sodium: nil, portions: [summary.defaultPortion!]), context: context)
        }
        save("Brisket Spice Rub")
        save("Marinara Sauce")
        try context.save()
        let brisket = await filled("brisket from joe's trattoria") { _ in nil }
        #expect(brisket.found.first?.name == "Brisket")
        let sauce = await filled("marinara sauce from joe's trattoria") { _ in nil }
        #expect(sauce.found.first?.name == "Marinara Sauce")
        #expect(sauce.found.first?.food.summary.brand == "Joe's Trattoria")
    }

    @Test func accentsDontMatter() async throws {
        #expect(FoodSearch.tokens("Jalapeño Café’s") == ["jalapeno", "cafes"])
        let db = try #require(FoodDatabase.shared)
        #expect(await !db.search("jalapeño ", limit: 5, personal: []).isEmpty)
    }

    @Test func knowsWhenTheCityWasSaid() {
        #expect(RestaurantLookup.namesCity("joe's pizza in new york"))
        #expect(!RestaurantLookup.namesCity("zuni cafe"))
        #expect(!RestaurantLookup.namesCity("in n out"))
    }

    @Test func countsAnOrderOnce() {
        #expect(RestaurantLookup.servings(SpokenItem(name: "fish tacos", quantity: 3)) == 1)
        #expect(RestaurantLookup.servings(SpokenItem(name: "cheeseburger", quantity: 2)) == 2)
        #expect(RestaurantLookup.servings(SpokenItem(name: "fish taco", quantity: 1)) == 1)
        #expect(RestaurantLookup.servings(SpokenItem(name: "ramen", quantity: 0.5)) == 0.5)
        #expect(RestaurantLookup.servings(SpokenItem(name: "ramen")) == 1)
    }

    @Test func givesUpInTime() async {
        #expect(await RestaurantLookup.first(within: .milliseconds(50)) { try? await Task.sleep(for: .seconds(5)); return 1 } == nil)
        #expect(await RestaurantLookup.first(within: .seconds(5)) { 1 } == 1)
    }

    // MARK: Published numbers and corrections

    /// Lines as PDFKit reads them from a real nutrition guide, wrapped names, misprint and all.
    static let guide = """
        NUTRITIONAL INFORMATION
        CALORIES
        CAL. FROM FAT
        TOTAL FAT (G)
        SATURATED FAT (G)
        TRANS FAT (G)
        CHOLESTEROL (MG)
        SODIUM (MG)
        CARBOHYDRATES (G)
        DIETARY FIBER (G)
        SUGARS (G)
        PROTEIN (G)
        ALLERGENS
        GRAND BREAKFASTS Includes eggs, hashbrowns, choice of bread, and choice of meat
        One-Egger*
        (egg & hashbrowns) 350 220 25 3.5 0 185 340 22 1 1 8 e, s
        choice of toast
        (w/margarine)
        White 150 60 6 1 0 0 250 21 < 1 2 3 s, w
        choice of meat
        Bacon 80 50 6 2 0 10 500 0 0 0 6
        One-Egger* with Pancake
        (add choice of meat) 430 140 15 3 ** 205 1060 57 2 0 14 e, m, s, w
        Two-Egger*
        (eggs & hashbrowns) 700 450 20 7 0 370 670 43 3 2 15 e, s
        choice of toast
        (w/margarine)
        White 300 110 12 2.5 0 0 490 42 2 4 6 s, w
        choice of meat
        Bacon 160 100 12 4 0 20 1000 0 0 0 12
        A LA CARTE FAVORITES
        Pancakes (two) 300 35 4 1 ** 20 970 57 2 ** 8 m, s, w
        Pancakes (four) 600 70 8 1.5 ** 35 1930 113 4 ** 16 m, s, w
        Hashbrowns 440 240 27 2 0 0 480 43 3 2 3 s
        Egg* 130 100 11 2.5 ** 185 95 0 0 0 6 e, s
        Toast white (w/margarine) 300 110 12 2.5 0 0 490 42 2 4 6 s, w
        Meat (full)
        Bacon 160 100 12 4 0 20 1000 0 0 0 12
        Hamburger patty 250 150 16 6 1 85 85 0 0 0 25
        Syrup 110 0 0 0 0 0 20 29 0 22 0
        Giant Hamburger
        (white bun) 660 270 30 8 1 95 770 64 4 12 34 e, s, w
        Bacon Cheeseburger
        (white bun) 970 470 54 20 1 160 2300 67 4 15 51 e, m, s, w
        Jam (assorted flavors) 350 0 0 0 0 0 2 9 0 8 0
        """.split(separator: "\n").map(String.init)

    var nations: RestaurantVisit {
        RestaurantVisit(restaurant: Restaurant(name: "Nation's Giant Hamburgers", address: nil, website: site),
                        pages: [RestaurantMenu.Page(url: URL(string: "https://nations.example/nutrition.pdf")!, lines: Self.guide)])
    }

    @Test func readsANutritionGuide() throws {
        let rows = NutritionTable.rows(in: Self.guide)
        let two = try #require(rows.first { $0.name == "Two-Egger" })
        #expect(two.about == "eggs & hashbrowns")
        // The guide misprints 20 g of fat; 450 calories from fat are 50.
        #expect([two.kcal, two.protein, two.carbs, two.fat] == [700, 15, 43, 50])
        #expect(two.choices.map(\.what) == ["toast", "meat"])
        #expect(two.choices.last?.options == ["Bacon"])
        #expect(rows.contains { $0.name == "One-Egger with Pancake" && $0.kcal == 430 })
        // Its calories can't be right, so it isn't used.
        #expect(!rows.contains { $0.name.hasPrefix("Jam") })

        let web = RestaurantMenu.parse("""
            <table><tr><th>Item</th><th>Calories</th><th>Total Fat (g)</th><th>Carbs (g)</th><th>Protein (g)</th></tr>
            <tr><td>Fried Rice</td><td>1,050</td><td>38</td><td>140</td><td>30</td></tr><tr><td>Pho</td><td>480g</td></tr></table>
            """, url: site)
        #expect(NutritionTable.rows(in: web.lines).map { "\($0.name) \($0.kcal)" } == ["Fried Rice 1050.0"])
        #expect(NutritionTable.rows(in: visit.pages[0].lines).isEmpty)
    }

    @Test func matchesHowPeopleSayIt() {
        let rows = NutritionTable.rows(in: Self.guide)
        func find(_ text: String) -> String? {
            MealParser.parse(text).items.first.flatMap { NutritionTable.find($0, in: rows) }.map { "\($0.row.name) \(Int($0.row.kcal)) ×\($0.quantity)" }
        }
        #expect(find("a double egg") == "Two-Egger 700 ×1.0")
        #expect(find("double egger") == "Two-Egger 700 ×1.0")
        #expect(find("a two egger") == "Two-Egger 700 ×1.0")
        #expect(find("two eggs") == "Egg 130 ×2.0")
        #expect(find("two pancakes") == "Pancakes 300 ×1.0")
        #expect(find("3 pancakes") == "Pancakes 300 ×1.5")
        #expect(find("hash browns") == "Hashbrowns 440 ×1.0")
        #expect(find("bacon") == "Bacon 160 ×1.0")
        #expect(find("white toast") == "Toast white 300 ×1.0")
        #expect(find("a hamburger") == "Giant Hamburger 660 ×1.0")
        #expect(find("a burger") == "Giant Hamburger 660 ×1.0")
        #expect(find("a triple egger") == nil)
        #expect(find("carbonara") == nil)
    }

    static let breakfast = "I had a double egg from Nations but I didn't eat the hashbrowns with a side of two pancakes with some syrup on it"

    @Test func hearsTheWholeSentence() {
        let items = MealParser.parse(Self.breakfast).items
        #expect(items.map(\.name) == ["double egg", "pancakes", "syrup"])
        #expect(items.map(\.without) == [["hashbrowns"], [], []])
        #expect(items[1].quantity == 2)
        #expect(items.allSatisfy { $0.place?.name == "nations" })
        #expect(MealParser.parse("a burger, no onions, and fries").items.map { "\($0.name)-\($0.without)" } == ["burger-[\"onions\"]", "fries-[]"])
        #expect(MealParser.parse("eggs with a sie of two pancakes").items.map(\.name) == ["eggs", "pancakes"])
        #expect(MealParser.parse("a coke no sugar").items.map(\.name) == ["coke no sugar"])
    }

    func ask(_ text: String, after: CoachModel.Previous? = nil) async throws -> (CoachModel.Lookup, CoachModel.Previous) {
        let visit = nations
        IntentEnvironment.visitRestaurant = { _ in visit }
        defer { IntentEnvironment.visitRestaurant = { _ in nil } }
        let answer = await CoachModel.answer(text, after: after, context: context, now: now, understand: { MealParser.parse($0) })
        guard case .found(let lookup) = answer else { throw CocoaError(.featureUnsupported) }
        return (lookup, .init(id: UUID(), items: lookup.items, missing: lookup.unresolved, meal: lookup.meal, choices: lookup.openChoices))
    }

    @Test func answersWithTheRestaurantsNumbers() async throws {
        try #require(FoodDatabase.shared != nil)
        let (meal, previous) = try await ask(Self.breakfast)
        #expect(meal.items.map(\.food.name) == ["Two-Egger, no hashbrowns", "Pancakes", "Syrup"])
        #expect(meal.items.map { $0.food.kcal.rounded() } == [260, 300, 110])
        #expect(meal.missing.isEmpty)
        #expect(meal.notes == ["Did you have toast or meat? Tell me which and I'll add it."])

        // More of it, and less of it.
        let (more, _) = try await ask("I also had bacon", after: previous)
        #expect(more.kcal.rounded() == 830)
        #expect(more.replaces == previous.id)
        // Just answering what it asked.
        let (both, _) = try await ask("white toast and bacon", after: previous)
        #expect(both.kcal.rounded() == 1130)
        #expect(both.notes.isEmpty)
        #expect(try await ask("a hamburger from nations", after: previous).0.items.count == 1)
        let (less, _) = try await ask("actually no syrup", after: previous)
        #expect(less.items.map(\.food.name) == ["Two-Egger, no hashbrowns", "Pancakes"])
        let (four, _) = try await ask("it was four pancakes", after: previous)
        #expect(four.kcal.rounded() == 970)
    }

    @Test func aCorrectionChangesTheAnswer() async throws {
        try #require(FoodDatabase.shared != nil)
        let egg = SpokenItem(name: "egg", quantity: 1, place: SpokenPlace(name: "nations", isChain: false), without: ["hashbrowns"])
        let previous = CoachModel.Previous(id: UUID(), missing: [egg])
        let (fixed, _) = try await ask("That’s just wrong. It’s a double egger from Nations", after: previous)
        #expect(fixed.items.map(\.food.name) == ["Two-Egger, no hashbrowns"])
        #expect(fixed.missing.isEmpty)
        // With nothing before it, it's still the food.
        #expect(try await ask("That's just wrong. It's a double egger from Nations").0.items.map(\.food.name) == ["Two-Egger"])
        guard case .asking = await CoachModel.answer("that's wrong", after: previous, context: context, now: now) else { Issue.record("didn't ask"); return }
    }

    @Test func readsFollowUps() {
        #expect(MealFollowUp.read("a burger and fries") == .new("a burger and fries"))
        #expect(MealFollowUp.read("No, it was three tacos") == .replace("three tacos"))
        #expect(MealFollowUp.read("no I meant the salmon") == .replace("the salmon"))
        #expect(MealFollowUp.read("nope that's not right") == .complaint)
        #expect(MealFollowUp.read("I didn't eat the pancakes") == .remove(["pancakes"]))
        #expect(MealFollowUp.read("no, I didn't have the bacon or the toast") == .remove(["bacon", "toast"]))
        #expect(MealFollowUp.read("also a coffee") == .add("a coffee"))
        #expect(MealFollowUp.read("i also had wheat toast") == .add("wheat toast"))
        #expect(MealFollowUp.read("a burger with no onions") == .new("a burger with no onions"))
    }
}
