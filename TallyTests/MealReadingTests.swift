import Foundation
import SwiftData
import Testing
@testable import Tally

/// What the Coach does with what the model read, without running the model.
@MainActor
struct MealReadingTests {
    typealias Food = MealReading.Food

    func read(_ text: String, _ kind: GeneratedReading.Kind, at place: String? = nil, meal: [Food] = [],
              _ foods: [(String, Double, Bool, Int)]) -> MealReading {
        MealReading.checked(GeneratedReading(kind: kind, restaurant: place, foods: foods.map {
            GeneratedMention(food: $0.0, amount: $0.1, eaten: $0.2, number: $0.3)
        }), said: text, meal: meal)
    }
    let burger = [Food(name: "burger", amount: 1, place: "Joe's Diner"), Food(name: "fries", amount: 1, place: "Joe's Diner")]

    @Test func dropsWhatWasntSaid() {
        let r = read("just a protein shake", .newMeal, at: "Protein Shack", [("protein shake", 1, true, 0), ("banana", 1, true, 0)])
        #expect(r.place == nil)
        #expect(r.mentions.map(\.name) == ["protein shake"])
    }

    @Test func placesMustHaveBeenSaid() {
        func place(_ p: String?, _ text: String) -> String? { read(text, .newMeal, at: p, [("brisket", 0, true, 0)]).place }
        #expect(place("Taco Bell", "brisket from Sam's") != "Taco Bell")
        #expect(place("home", "brisket at home") == nil)
        #expect(place("Franklin Barbecue", "brisket from franklin barbecue in austin") == "franklin barbecue in austin")
    }

    /// The model called it "egg" and forgot the pancakes.
    @Test func fixesWhatTheModelDrops() async throws {
        try #require(FoodDatabase.shared != nil)
        let said = RestaurantTests.breakfast
        let r = await MealReading.withForgotten(read(said, .newMeal, at: "Nations", [("egg", 2, true, 0), ("hashbrown", 0, false, 0)]), said: said)
        let items = r.applied(to: []).map { SpokenItem($0, was: nil) }
        #expect(items.map(\.phrase) == ["double egg", nil, nil])
        #expect(items.dropFirst().map(\.name) == ["pancakes", "syrup"])
        #expect(items.first?.without.count == 1)
        #expect(items.dropFirst().first?.quantity == 2)
    }

    @Test func needsAWordToLeaveAFoodOut() {
        let r = read("a salad hold the croutons, and a coke", .newMeal, [("salad", 0, false, 0), ("croutons", 0, false, 0), ("coke", 0, false, 0)])
        let meal = r.applied(to: [])
        #expect(meal.map(\.food.name) == ["salad", "coke"])
        #expect(meal.first?.food.without == ["croutons"])
    }

    @Test func halvesOnlyWhatWasShared() {
        let r = read("a burrito, and split a horchata with a friend", .newMeal, [("burrito", 0.5, true, 0), ("horchata", 0.5, true, 0)])
        #expect(r.mentions.map(\.amount) == [nil, 0.5])
    }

    @Test func keepsUnits() {
        let r = read("two slices of toast, 100g rice, a 6 oz sirloin and medium fries", .newMeal,
                     [("toast", 2, true, 0), ("rice", 100, true, 0), ("sirloin", 0, true, 0), ("medium fries", 0, true, 0)])
        #expect(r.mentions.map(\.name) == ["toast", "rice", "sirloin", "fries"])
        #expect(r.mentions.map(\.unit) == ["slice", "g", "oz", "medium"])
        #expect(r.mentions.map(\.amount) == [2, 100, 6, nil])
        #expect(read("a quarter pounder", .newMeal, [("quarter pounder", 0.25, true, 0)]).mentions.map(\.amount) == [nil])
    }

    @Test func changesOnlyWhatWasCorrected() {
        let changed = read("that's wrong, it was a cheeseburger", .change, meal: burger, [("cheeseburger", 0, true, 1)]).applied(to: burger)
        #expect(changed.map(\.food.name) == ["cheeseburger", "fries"])
        #expect(changed.map(\.isChanged) == [true, false])
        #expect(changed.first?.food.place == "Joe's Diner")
        // More on it, not instead of it.
        let more = read("it had bacon on it too", .change, meal: burger, [("bacon", 0, true, 1)]).applied(to: burger)
        #expect(more.map(\.food.name) == ["burger", "fries", "bacon"])
        let less = read("I gave the fries to my kid", .change, meal: burger, [("fries", 0, true, 2)]).applied(to: burger)
        #expect(less.map(\.food.name) == ["burger"])
        let moved = read("it was from Sam's", .change, at: "Sam's", meal: burger, []).applied(to: burger)
        #expect(moved.map(\.food.place) == ["Sam's", "Sam's"])
    }

    @Test func aNamedMealStartsAnother() {
        let r = read("Lunch: a tuna sandwich", .change, meal: burger, [("tuna sandwich", 0, true, 0)])
        #expect(r.kind == .newMeal)
        #expect(r.applied(to: burger).map(\.food.name) == ["tuna sandwich"])
    }

    @Test func neverShowsANumberItWasntGiven() {
        let facts = "Two-Egger: 1,260 kcal, 14 g protein"
        #expect(CoachReply.checked("That's 1,260 kcal.", facts: facts) == "That's 1,260 kcal.")
        #expect(CoachReply.checked("It has 14 g of protein. You need 50 g a day.", facts: facts) == "It has 14 g of protein.")
        #expect(CoachReply.checked("About 900 kcal.", facts: facts) == nil)
    }

    @Test func answersFromTallysNumbers() {
        var facts = CoachReply.Facts(foods: [.init(name: "Burrito", kcal: 590, protein: 26.4, carbs: 70, fat: 20, source: "typical numbers"),
                                             .init(name: "Horchata", kcal: 110, protein: 4, carbs: 26, fat: 1, source: "typical numbers")])
        #expect(CoachReply.plain(.protein, facts) == "That meal has 30 g of protein (Burrito 26, Horchata 4).")
        #expect(CoachReply.plain(.source, facts) == "These numbers come from typical numbers.")
        #expect(CoachReply.plain(.general, facts) == nil)
        #expect(CoachReply.plain(.lighter, facts) == nil)
        facts.lighter = [("Hamburger", 450)]
        #expect(CoachReply.plain(.lighter, facts) == "Lighter picks include Hamburger (450 kcal).")
    }

    @Test func keepsTheRestAndAnswersQuestions() async throws {
        try #require(FoodDatabase.shared != nil)
        let container = try ModelContainer(for: LogEntry.self, UserFood.self, SavedMeal.self, BodyEntry.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = ModelContext(container)
        let first = await CoachModel.answer("a banana and a glass of milk", context: context, now: .now, understand: { MealParser.parse($0) })
        guard case .found(let lookup) = first else { Issue.record("not found"); return }
        let before = CoachModel.Previous(id: UUID(), items: lookup.items, meal: lookup.meal)
        let second = await CoachModel.answer("it was two bananas", after: before, context: context, now: .now, read: { text, meal in
            #expect(meal.map(\.name) == ["banana", "milk"])
            return MealReading(kind: .change, mentions: [.init(name: "banana", amount: 2, about: 0)])
        })
        guard case .found(let fixed) = second else { Issue.record("not found"); return }
        #expect(fixed.items.count == 2)
        #expect(fixed.items.first?.food.quantity == 2)
        #expect(fixed.items.last?.id == lookup.items.last?.id)
        #expect(fixed.replaces == before.id)

        let old = IntentEnvironment.reply
        defer { IntentEnvironment.reply = old }
        IntentEnvironment.reply = { _, facts in facts.foods.count == 2 && facts.day != nil ? "yes" : "no" }
        guard case .asking("yes") = await CoachModel.answer("how much protein is that?", after: before, context: context, now: .now,
                                                            read: { _, _ in MealReading(kind: .question, mentions: []) }) else { Issue.record("no answer"); return }
    }
}
