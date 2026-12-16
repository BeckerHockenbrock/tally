import AppIntents
import Foundation
import SwiftData
import Testing
@testable import Tally

/// Siri and Shortcuts (M8 Phase B): intents run against an in-memory diary with a fixed clock.
@MainActor
@Suite(.serialized)
final class SiriIntentsTests {
    let context: ModelContext
    let calendar: Calendar
    let defaults: UserDefaults
    let suite = "SiriIntentsTests-\(UUID().uuidString)"
    /// Thu 3 Dec 2026, 12:30 in New York: lunch time.
    let now: Date

    init() throws {
        let container = try ModelContainer(for: LogEntry.self, UserFood.self, SavedMeal.self, BodyEntry.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        context = ModelContext(container)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/New_York")!
        calendar = cal
        now = cal.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: 12, minute: 30))!
        defaults = UserDefaults(suiteName: suite)!
        let (context, defaults, now) = (context, defaults, now)
        IntentEnvironment.actions = { DiaryActions(context: context, defaults: defaults, calendar: cal, now: { now }) }
        IntentEnvironment.importWidgetLogs = { _ in }
        IntentEnvironment.afterWrite = { _ in }
        IntentEnvironment.burnedToday = { (nil, false) }
        IntentEnvironment.saveWeightToHealth = { _ in }
    }

    deinit { UserDefaults().removePersistentDomain(forName: suite) }

    var actions: DiaryActions { IntentEnvironment.actions() }
    var yesterday: Date { calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: now))! }
    func at(_ day: Date, _ hour: Int) -> Date { calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day)! }

    func entries() -> [LogEntry] {
        (try? context.fetch(FetchDescriptor<LogEntry>(sortBy: [SortDescriptor(\.date)]))) ?? []
    }

    func todays() -> [LogEntry] { entries().filter { calendar.isDate($0.date, inSameDayAs: now) } }

    func customFood(_ name: String, kcalPer100: Double) -> FoodDetail {
        let summary = FoodSummary(id: 0, sourceID: "custom:\(name.lowercased())", name: name, brand: nil, kind: "custom",
                                  source: "custom", kcal: kcalPer100, protein: 20, carbs: 5, fat: 2,
                                  defaultPortion: Portion(label: "1 scoop", grams: 40))
        let food = FoodDetail(summary: summary, fiber: nil, sugar: nil, sodium: nil,
                              portions: [Portion(label: "1 scoop", grams: 40), .gram, .ounce], dataYear: nil)
        FoodLibrary.remember(food, context: context)
        return food
    }

    func breakfastMeal() -> SavedMeal {
        let items = [SavedMeal.Item(quickAdd: "Eggs", nutrition: Nutrition(kcal: 140, protein: 12, carbs: 1, fat: 10)),
                     SavedMeal.Item(quickAdd: "Toast", nutrition: Nutrition(kcal: 90, protein: 3, carbs: 16, fat: 1))]
        return SavedMeals.create(name: "Eggs on toast", items: items, meal: .breakfast, context: context)
    }

    // MARK: Finding foods

    @Test func spokenFillerWordsAreDropped() {
        #expect(FoodLookup.spokenQuery("a banana") == "banana")
        #expect(FoodLookup.spokenQuery("My protein shake") == "protein shake")
        #expect(FoodLookup.spokenQuery("some of the oatmeal") == "oatmeal")
        // A food named only a filler word is still found.
        #expect(FoodLookup.spokenQuery("a") == "a")
    }

    @Test func yourOwnFoodResolvesOnItsOwn() async throws {
        let shake = customFood("Protein shake", kcalPer100: 300)
        context.insert(LogEntry(date: at(yesterday, 8), meal: .breakfast, food: shake, quantity: 1,
                                portion: Portion(label: "1 scoop", grams: 40)))
        let found = try await FoodEntityQuery().entities(matching: "my protein shake")
        #expect(found.map(\.id) == [shake.summary.sourceID])
    }

    @Test func aPlainSpokenFoodResolvesFromTheDatabase() async throws {
        try #require(FoodDatabase.shared != nil)
        for spoken in ["a banana", "an apple", "some chicken"] {
            let found = try await FoodEntityQuery().entities(matching: spoken)
            #expect(found.count == 1, "\(spoken): \(found.map(\.name))")
        }
        // Several kinds and none named just that: Siri asks.
        #expect(try await FoodEntityQuery().entities(matching: "chicken sandwich").count > 1)
    }

    @Test func anUnclearNameOffersTheTopThree() {
        func food(_ id: Int64, _ name: String) -> FoodSummary {
            FoodSummary(id: id, sourceID: "test:\(id)", name: name, brand: "Brand", kind: "branded", source: "test",
                        kcal: 100, protein: 1, carbs: 1, fat: 1, defaultPortion: nil)
        }
        let results = [food(1, "Chicken nuggets"), food(2, "Chicken soup"), food(3, "Chicken salad"), food(4, "Chicken wrap")]
        #expect(FoodLookup.pick(results, query: "chicken").map(\.id) == [1, 2, 3])
        // Named exactly what was said: no question.
        let exact = [food(5, "Chicken soup"), food(6, "Chicken noodle soup")]
        #expect(FoodLookup.pick(exact, query: "the chicken soup").map(\.id) == [5])
        #expect(FoodLookup.pick([food(7, "Anything")], query: "something").map(\.id) == [7])
        #expect(FoodLookup.pick([], query: "x").isEmpty)
    }

    @Test func suggestionsAreFavoritesThenWhatYouHaveAtThisMeal() throws {
        let shake = customFood("Protein shake", kcalPer100: 300)
        let bar = customFood("Granola bar", kcalPer100: 450)
        let soup = customFood("Lentil soup", kcalPer100: 80)
        FoodLibrary.setFavorite(bar, true, context: context)
        context.insert(LogEntry(date: at(yesterday, 12), meal: .lunch, food: soup, quantity: 300, portion: .gram))
        context.insert(LogEntry(date: at(yesterday, 8), meal: .breakfast, food: shake, quantity: 40, portion: .gram))
        let ids = FoodLookup.suggested(context: context, meal: .lunch, now: now).map(\.sourceID)
        #expect(ids == [bar.summary.sourceID, soup.summary.sourceID, shake.summary.sourceID])
    }

    // MARK: Logging

    @Test func logFoodUsesLastTimesAmountAndTheMealForNow() async throws {
        let shake = customFood("Protein shake", kcalPer100: 300)
        context.insert(LogEntry(date: at(yesterday, 8), meal: .breakfast, food: shake, quantity: 2,
                                portion: Portion(label: "1 scoop", grams: 40)))
        _ = try await LogFoodIntent(food: FoodEntity(shake.summary)).perform()
        let logged = try #require(todays().first)
        #expect(logged.meal == .lunch)
        #expect(logged.quantity == 2)
        #expect(abs(logged.nutrition.kcal - 240) < 0.01)
    }

    @Test func logFoodToANamedMealWithAnAmount() async throws {
        let shake = customFood("Protein shake", kcalPer100: 300)
        var intent = LogFoodIntent(food: FoodEntity(shake.summary), meal: .breakfast)
        intent.quantity = 100
        intent.unit = "g"
        _ = try await intent.perform()
        let logged = try #require(todays().first)
        #expect(logged.meal == .breakfast)
        #expect(abs(logged.nutrition.kcal - 300) < 0.01)
    }

    @Test func mealDefaultsToTheTimeOfDay() {
        let none: MealSlot? = nil
        #expect(none.meal(at: at(yesterday, 8), calendar: calendar) == .breakfast)
        #expect(none.meal(at: at(yesterday, 19), calendar: calendar) == .dinner)
        #expect(Optional(MealSlot.snacks).meal(at: at(yesterday, 8), calendar: calendar) == .snacks)
        #expect(MealSlot(.snacks).meal == .snacks)
    }

    @Test func unknownFoodSaysSo() async {
        let missing = FoodSummary(id: 0, sourceID: "test:gone", name: "Gone", brand: nil, kind: "", source: "",
                                  kcal: 1, protein: 0, carbs: 0, fat: 0, defaultPortion: nil)
        await #expect(throws: TallyIntentError.self) { try await LogFoodIntent(food: FoodEntity(missing)).perform() }
        #expect(entries().isEmpty)
    }

    @Test func savedMealLogsAndUndoRemovesTheWholeMeal() async throws {
        let saved = breakfastMeal()
        _ = try await LogSavedMealIntent(savedMeal: SavedMealEntity(saved), meal: .breakfast).perform()
        #expect(todays().count == 2)
        #expect(todays().allSatisfy { $0.meal == .breakfast })

        _ = try await UndoLastLogIntent().perform()
        #expect(entries().isEmpty)
        await #expect(throws: TallyIntentError.self) { try await UndoLastLogIntent().perform() }
    }

    @Test func snippetUndoRemovesThatLogEvenAfterAnother() async throws {
        let first = try #require(actions.quickAdd(Nutrition(kcal: 300, protein: 0, carbs: 0, fat: 0)))
        actions.quickAdd(Nutrition(kcal: 200, protein: 0, carbs: 0, fat: 0))
        _ = try await UndoLogIntent(first).perform()
        #expect(todays().map(\.nutrition.kcal) == [200])
    }

    @Test func usualBreakfastFindsTheMealHadAtBreakfast() {
        let saved = breakfastMeal()
        #expect(SavedMealLookup.matching("my usual breakfast", context: context).map(\.id) == [saved.id])
        #expect(SavedMealLookup.matching("eggs on toast", context: context).map(\.id) == [saved.id])
        #expect(SavedMealLookup.matching("pizza", context: context).isEmpty)
    }

    @Test func quickAddWithMacros() async throws {
        var intent = QuickAddIntent()
        intent.calories = 400
        intent.meal = .lunch
        intent.protein = 30
        _ = try await intent.perform()
        let logged = try #require(todays().first)
        #expect(logged.nutrition.kcal == 400)
        #expect(logged.nutrition.protein == 30)
        #expect(logged.meal == .lunch)

        var empty = QuickAddIntent()
        empty.calories = 0
        await #expect(throws: TallyIntentError.self) { try await empty.perform() }
    }

    @Test func copiesYesterdaysLunchOrSaysThereIsNone() async throws {
        context.insert(LogEntry(date: at(yesterday, 12), meal: .lunch, quickAdd: "Burrito",
                                nutrition: Nutrition(kcal: 900, protein: 40, carbs: 100, fat: 30)))
        _ = try await CopyMealIntent(meal: .lunch).perform()
        #expect(todays().map(\.name) == ["Burrito"])
        await #expect(throws: TallyIntentError.self) { try await CopyMealIntent(meal: .dinner).perform() }
    }

    @Test func logsWeightInAnyUnit() async throws {
        var intent = LogWeightIntent()
        intent.weight = Measurement(value: 180, unit: .pounds)
        _ = try await intent.perform()
        let entry = try #require((try? context.fetch(FetchDescriptor<BodyEntry>()))?.first)
        #expect(abs(entry.weightKg - 81.65) < 0.01)

        intent.weight = Measurement(value: 0, unit: .kilograms)
        await #expect(throws: TallyIntentError.self) { try await intent.perform() }
    }

    // MARK: Speech

    @Test func whatSiriSays() {
        let goals = DayGoals(kcal: 2000, protein: 150, carbs: 200, fat: 70)
        let under = DayProgress(eaten: Nutrition(kcal: 1350, protein: 110, carbs: 100, fat: 40), goals: goals)
        #expect(IntentSpeech.left(under) == "You have 650 calories and 40 grams of protein left.")
        let over = DayProgress(eaten: Nutrition(kcal: 2120, protein: 160, carbs: 100, fat: 40), goals: goals)
        #expect(IntentSpeech.left(over) == "You're 120 calories over today.")
        #expect(IntentSpeech.kcalLeftShort(over) == "120 kcal over")

        let logged = DiaryActions.Logged(entryIDs: [], name: "Banana", meal: .breakfast, kcal: 105, date: now)
        #expect(IntentSpeech.logged(logged, under) == "Added Banana to breakfast, 110 calories. 650 left.")
        #expect(IntentSpeech.undone(logged) == "Removed Banana from breakfast.")

        let meals: [(meal: Meal, kcal: Double)] = [(.breakfast, 400), (.lunch, 620), (.dinner, 0), (.snacks, 330)]
        #expect(IntentSpeech.summary(meals, under)
                == "So far today: 1,350 calories. Breakfast 400, lunch 620 and snacks 330. 110 of 150 grams of protein.")
        #expect(IntentSpeech.summary([(.lunch, 0)], under) == "You haven't logged anything today.")
    }

    // MARK: Shortcuts

    @Test func appShortcutsStayWithinLimits() {
        let shortcuts = TallyShortcuts.appShortcuts
        #expect(shortcuts.count <= 10)
        #expect(shortcuts.count == 9)
        #expect(SiriSettingsView.examples.count == shortcuts.count)
    }
}
