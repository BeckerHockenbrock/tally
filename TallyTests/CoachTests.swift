import Foundation
import SwiftData
import Testing
@testable import Tally

/// Coach: what and where you ate, looked up on that place's menu.
@MainActor
@Suite(.serialized)
final class CoachTests {
    let context: ModelContext
    let defaults: UserDefaults
    let suite = "CoachTests-\(UUID().uuidString)"
    let now = Date(timeIntervalSince1970: 1_796_000_000)

    init() throws {
        let container = try ModelContainer(for: LogEntry.self, UserFood.self, SavedMeal.self, BodyEntry.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        context = ModelContext(container)
        defaults = UserDefaults(suiteName: suite)!
    }

    deinit { UserDefaults().removePersistentDomain(forName: suite) }

    func places(_ text: String) -> [String] {
        MealParser.parse(text).items.map { "\($0.name)@\($0.place?.name ?? "-")" }
    }

    func resolve(_ text: String) async -> MealResolver.Result {
        await MealResolver.resolve(MealParser.parse(text), context: context, now: now)
    }

    @Test func findsWhereYouAte() throws {
        try #require(FoodDatabase.shared != nil)
        #expect(places("a Big Mac and fries from McDonald's") == ["big mac@McDonald's", "fries@McDonald's"])
        #expect(places("At Chipotle I had a chicken bowl with white rice") == ["chicken bowl@Chipotle", "white rice@Chipotle"])
        #expect(places("I went to chick fil a and got 8 nuggets") == ["nuggets@Chick-fil-A"])
        #expect(places("chicken sandwich @ cfa for lunch") == ["chicken sandwich@Chick-fil-A"])
        #expect(places("for lunch at Taco Bell, 2 crunchy tacos") == ["crunchy tacos@Taco Bell"])
        // The place mid-sentence, with more food after it.
        #expect(places("a burrito from Chipotle and a coke") == ["burrito@Chipotle", "coke@Chipotle"])
    }

    @Test func eachFoodKeepsItsOwnPlace() throws {
        try #require(FoodDatabase.shared != nil)
        #expect(places("a latte from Starbucks and a chicken bowl from Chipotle") == ["latte@Starbucks", "chicken bowl@Chipotle"])
        #expect(places("at Starbucks I had a latte, then at Chipotle a chicken bowl") == ["latte@Starbucks", "chicken bowl@Chipotle"])
    }

    @Test func otherPlacesAreKeptApartFromTheFood() {
        #expect(places("a cheeseburger at Joe's Diner with fries") == ["cheeseburger@joe's diner", "fries@joe's diner"])
        #expect(places("two eggs at home") == ["eggs@-"])
        #expect(places("two eggs at 8am") == ["eggs@-"])
        #expect(places("oatmeal and a banana") == ["oatmeal@-", "banana@-"])
    }

    @Test func looksOnThePlacesMenu() async throws {
        try #require(FoodDatabase.shared != nil)
        for (text, names) in [
            ("a Big Mac and medium fries from McDonald's", ["Big Mac", "French Fries, Medium"]),
            ("8 nuggets from Chick-fil-A", ["Chick-fil-A Nuggets"]),
            ("12 nuggets from Chick-fil-A", ["12 Chick-fil-A Nuggets"]),
            ("chicken bowl with white rice, black beans and guac at Chipotle", ["Chicken", "White Rice", "Black Beans", "Guacamole"]),
            ("a chicken burrito from Chipotle", ["Chicken", "Flour Tortilla"]),
            ("a medium coke at McDonald's", ["Coca Cola, Medium"]),
            ("a slice of pepperoni pizza from dominos", ["Ultimate Pepperoni on Hand Tossed Crust, Medium"]),
            ("a burrito bowl with chicken from Chipotle", ["Chicken"]),
        ] {
            let r = await resolve(text)
            #expect(r.found.map(\.name) == names, "\(text)")
            #expect(r.missing.isEmpty, "\(text)")
            #expect(r.found.allSatisfy { $0.quantity == 1 }, "\(text): \(r.found.map(\.amount))")
        }
    }

    @Test func broaderChainSentences() async throws {
        try #require(FoodDatabase.shared != nil)
        for (text, names) in [
            ("a grande latte from Starbucks", ["Caffe Latte with 2% Milk, Grande"]),
            ("a chicken sandwich and waffle fries from chick-fil-a", ["Chick-fil-A Chicken Sandwich", "Waffle Potato Fries, Medium"]),
            ("2 crunchy tacos from Taco Bell", ["Crunchy Taco"]),
            ("a double double from in n out", ["Double Double Burger with Onion"]),
            ("a baconator from wendys", ["Baconator"]),
            ("a box combo from canes", ["Box Combo"]),
            ("a whopper at bk", ["Whopper Sandwich"]),
            ("a steak burrito bowl from Chipotle", ["Steak"]),
        ] {
            let r = await resolve(text)
            #expect(r.found.map(\.name) == names, "\(text)")
            #expect(r.missing.isEmpty, "\(text)")
        }
        // A guess away from the menu is at least the same kind of food, and says so.
        let sub = await resolve("footlong turkey sub from subway")
        #expect(sub.found.first?.name.lowercased().contains("sub") == true)
        #expect(sub.found.first?.origin == .notOnMenu("Subway"))
    }

    @Test func saysWhenItIsntFromTheMenu() async throws {
        try #require(FoodDatabase.shared != nil)
        let unknown = await resolve("a cheeseburger at Joe's Diner")
        #expect(unknown.found.first?.origin == .noMenu("Joe's Diner"))
        #expect(!unknown.allClear)

        let offMenu = await resolve("a banana from Wingstop")
        #expect(offMenu.found.first?.origin == .notOnMenu("Wingstop"))
        #expect(!offMenu.allClear)
    }

    @Test func modelPlacesMustHaveBeenSaid() throws {
        try #require(FoodDatabase.shared != nil)
        let said = "a burrito from chipotle"
        func place(_ p: String) -> SpokenPlace? {
            MealUnderstanding.spokenMeal(GeneratedMeal(meal: "", items: [
                GeneratedItem(name: "burrito", quantity: 1, unit: "", place: p)]), said: said).items.first?.place
        }
        #expect(place("Chipotle") == SpokenPlace(name: "Chipotle", isChain: true))
        #expect(place("Taco Bell") == nil)
        #expect(place("") == nil)
    }

    @Test func offersOtherSizesNotCombos() async throws {
        try #require(FoodDatabase.shared != nil)
        let fries = try #require(await resolve("medium fries from McDonald's").found.first)
        #expect(fries.name == "French Fries, Medium")
        #expect(Set(fries.alternatives.map(\.name)).isSuperset(of: ["French Fries, Small", "French Fries, Large"]))
        #expect(!fries.alternatives.contains { $0.name.contains("Extra Value Meal") })

        let large = try #require(fries.alternatives.first { $0.name == "French Fries, Large" })
        let swapped = try #require(await MealResolver.swap(fries, to: large, context: context, now: now))
        #expect(swapped.name == "French Fries, Large")
        #expect(swapped.quantity == 1)
        #expect(swapped.alternatives.first?.name == "French Fries, Medium")
    }

    @Test func asksTheModelOnlyWhenUnsure() async throws {
        try #require(FoodDatabase.shared != nil)
        var asked: [String] = []
        for text in ["Big Mac and medium fries at McDonald's", "a cheeseburger at Joe's Diner"] {
            _ = await CoachModel.answer(text, context: context, now: now) { asked.append($0); return MealParser.parse($0) }
        }
        #expect(asked == ["a cheeseburger at Joe's Diner"])
    }

    @Test func theModelsUnitMustHaveBeenSaid() {
        #expect(MealUnderstanding.unit("tbsp", said: "white rice and guac from Chipotle") == nil)
        #expect(MealUnderstanding.unit("one", said: "one egg white bite") == nil)
        #expect(MealUnderstanding.unit("slice", said: "3 slices of pizza") == "slice")
        #expect(MealUnderstanding.unit("grande", said: "a grande latte") == "grande")
        #expect(MealUnderstanding.unit("g", said: "100g greek yogurt") == "g")
    }

    @Test func theModelsMealMustHaveBeenSaid() {
        #expect(!MealUnderstanding.wasSaid(.lunch, in: "chicken bowl from Chipotle"))
        #expect(MealUnderstanding.wasSaid(.lunch, in: "Lunch today: a chicken bowl"))
        #expect(MealUnderstanding.wasSaid(.dinner, in: "supper was soup"))
        #expect(MealUnderstanding.wasSaid(.snacks, in: "snacks: an apple"))
    }

    @Test func addsOnceAndUndoes() async throws {
        try #require(FoodDatabase.shared != nil)
        let model = CoachModel()
        let actions = DiaryActions(context: context, defaults: defaults, now: { [now] in now })
        model.send("a Big Mac from McDonald's for dinner", context: context, now: now)
        while model.isThinking { try await Task.sleep(for: .milliseconds(20)) }
        let id = try #require(model.messages.last?.id)
        let lookup = try #require(model.lookup(id))
        #expect(lookup.meal == .dinner)
        func count() throws -> Int { try context.fetchCount(FetchDescriptor<LogEntry>()) }
        #expect(try count() == 0)

        model.setAmount(2, lookup.items[0].food.portion, item: lookup.items[0].id, in: id)
        model.add(id, actions: actions)
        model.add(id, actions: actions)
        let entries = try context.fetch(FetchDescriptor<LogEntry>())
        #expect(entries.count == 1)
        #expect(entries.first?.quantity == 2)
        #expect(entries.first?.meal == .dinner)

        model.undo(id, actions: actions)
        #expect(try count() == 0)
        #expect(model.lookup(id)?.logged == nil)
    }
}
