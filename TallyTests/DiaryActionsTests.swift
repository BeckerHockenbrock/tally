import Foundation
import SwiftData
import Testing
@testable import Tally

/// The shared diary writer used by Siri, notifications, widgets and one-tap logs (M8 Phase A).
@MainActor
final class DiaryActionsTests {
    let context: ModelContext
    let calendar: Calendar
    let defaults: UserDefaults
    let suite = "DiaryActionsTests-\(UUID().uuidString)"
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
    }

    deinit { UserDefaults().removePersistentDomain(forName: suite) }

    var actions: DiaryActions {
        let now = now
        return DiaryActions(context: context, defaults: defaults, calendar: calendar, now: { now })
    }

    var yesterday: Date { calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: now))! }

    func at(_ day: Date, _ hour: Int) -> Date { calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day)! }

    func allEntries() -> [LogEntry] {
        (try? context.fetch(FetchDescriptor<LogEntry>(sortBy: [SortDescriptor(\.date)]))) ?? []
    }

    // MARK: Logging

    @Test func logsAFoodByIDWithLastTimesAmountToTheMealForNow() async throws {
        let food = MealCopyTests.food("Greek yogurt", kcalPer100: 100)
        FoodLibrary.remember(food, context: context)
        context.insert(LogEntry(date: at(yesterday, 8), meal: .breakfast, food: food, quantity: 170, portion: .gram))

        let logged = try #require(await actions.logFood(sourceID: food.summary.sourceID))
        #expect(logged.meal == .lunch)
        #expect(logged.name == "Greek yogurt")
        #expect(abs(logged.kcal - 170) < 0.01)
        let today = actions.totals()
        #expect(today.entries == 1)
        #expect(abs(today.total.kcal - 170) < 0.01)
    }

    @Test func logsAFoodWithAGivenAmountAndMeal() async throws {
        let food = MealCopyTests.food("Oats", kcalPer100: 380)
        FoodLibrary.remember(food, context: context)
        let logged = try #require(await actions.logFood(sourceID: food.summary.sourceID, quantity: 40, unit: "g",
                                                        meal: .breakfast))
        #expect(logged.meal == .breakfast)
        // 40 g × 380 kcal/100 g = 152, shown rounded like a food label.
        #expect(logged.kcal == 150)
    }

    @Test func unknownFoodLogsNothing() async {
        #expect(await actions.logFood(sourceID: "test:nothing-here") == nil)
        #expect(allEntries().isEmpty)
    }

    @Test func quickAddFillsCaloriesFromMacrosAndUsesTheDefaultName() throws {
        let logged = try #require(actions.quickAdd(Nutrition(kcal: 0, protein: 30, carbs: 10, fat: 5)))
        #expect(logged.kcal == 205)
        #expect(logged.name == QuickAddView.defaultName)
        #expect(allEntries().first?.isQuickAdd == true)
        #expect(actions.quickAdd(Nutrition(kcal: 0, protein: 0, carbs: 0, fat: 0)) == nil)
    }

    @Test func logsASavedMealAsOneUndoableBatch() throws {
        let items = [SavedMeal.Item(quickAdd: "Eggs", nutrition: Nutrition(kcal: 140, protein: 12, carbs: 1, fat: 10)),
                     SavedMeal.Item(quickAdd: "Toast", nutrition: Nutrition(kcal: 90, protein: 3, carbs: 16, fat: 1))]
        let saved = SavedMeals.create(name: "Usual breakfast", items: items, meal: .breakfast, context: context)

        let logged = try #require(actions.logSavedMeal(saved, meal: .breakfast))
        #expect(logged.entryIDs.count == 2)
        #expect(logged.kcal == 230)
        #expect(actions.lastLogged == logged)

        #expect(actions.undoLast() == logged)
        #expect(allEntries().isEmpty)
        #expect(actions.lastLogged == nil)
        #expect(actions.undoLast() == nil)
    }

    @Test func copiesYesterdaysLunch() throws {
        context.insert(LogEntry(date: at(yesterday, 12), meal: .lunch, quickAdd: "Burrito",
                                nutrition: Nutrition(kcal: 900, protein: 40, carbs: 100, fat: 30)))
        context.insert(LogEntry(date: at(yesterday, 13), meal: .lunch, quickAdd: "Soda",
                                nutrition: Nutrition(kcal: 150, protein: 0, carbs: 39, fat: 0)))

        let logged = try #require(actions.copyMeal(.lunch, from: yesterday))
        #expect(logged.name == "Yesterday's lunch")
        #expect(logged.kcal == 1050)
        #expect(actions.totals().entries == 2)
        #expect(actions.copyMeal(.dinner, from: yesterday) == nil)
    }

    @Test func undoSkipsEntriesAlreadyDeleted() throws {
        let logged = try #require(actions.quickAdd(Nutrition(kcal: 300, protein: 0, carbs: 0, fat: 0)))
        allEntries().forEach(context.delete)
        #expect(actions.undo(logged) == 0)
        #expect(actions.undoLast() == nil)
    }

    @Test func recordsWidgetLogsAsTheLastLog() throws {
        let entry = LogEntry(date: now, meal: .lunch, quickAdd: "Apple",
                             nutrition: Nutrition(kcal: 95, protein: 0, carbs: 25, fat: 0))
        context.insert(entry)
        actions.recordLogged([entry], name: "Apple")
        #expect(actions.lastLogged?.entryIDs == [entry.id])
        #expect(actions.undoLast()?.name == "Apple")
        #expect(allEntries().isEmpty)
    }

    @Test func loggedMealsListsOnlyMealsWithFood() throws {
        actions.quickAdd(Nutrition(kcal: 300, protein: 0, carbs: 0, fat: 0), meal: .breakfast)
        actions.quickAdd(Nutrition(kcal: 100, protein: 0, carbs: 0, fat: 0), meal: .snacks)
        #expect(actions.loggedMeals() == [.breakfast, .snacks])
    }

    // MARK: Weigh-ins

    @Test func logsAWeighIn() throws {
        let entry = try #require(actions.logWeight(kg: 82.4, bodyFat: 0.18))
        #expect(entry.weightKg == 82.4)
        #expect(entry.date == now)
        #expect(actions.logWeight(kg: 0) == nil)
        #expect(((try? context.fetch(FetchDescriptor<BodyEntry>())) ?? []).count == 1)
    }

    // MARK: What's left

    @Test func remainingUsesTheFixedGoalsByDefault() {
        actions.quickAdd(Nutrition(kcal: 700, protein: 50, carbs: 60, fat: 20))
        let left = actions.remaining(healthConnected: false)
        #expect(left.goals.kcal == Goals.defaults[Goals.kcalKey]!)
        #expect(left.kcalLeft == Goals.defaults[Goals.kcalKey]! - 700)
        #expect(left.proteinLeft == Goals.defaults[Goals.proteinKey]! - 50)
    }

    @Test func remainingScalesPercentMacrosWithAHealthGoal() {
        defaults.set(2000.0, forKey: Goals.kcalKey)
        defaults.set(150.0, forKey: Goals.proteinKey)
        defaults.set(Goals.MacroMode.percent.rawValue, forKey: Goals.macroModeKey)
        defaults.set(true, forKey: AppleHealth.Keys.addExercise)
        let burned = Burned(active: 500, resting: 1700)

        let goals = DayGoals.read(burned: burned, healthConnected: true, defaults: defaults)
        #expect(goals.kcal == CalorieGoal.goal(fixed: 2000, burned: burned,
                                                mode: CalorieGoal.mode(maintenance: false, addExercise: true)))
        #expect(abs(goals.protein - 150 * goals.kcal / 2000) < 0.001)

        // Not connected: Health's numbers don't count.
        #expect(DayGoals.read(burned: burned, healthConnected: false, defaults: defaults).kcal == 2000)
    }

    @Test func copyNames() {
        func name(_ daysAgo: Int) -> String {
            let d = calendar.date(byAdding: .day, value: -daysAgo, to: now)!
            return DiaryActions.copyName(.dinner, from: d, now: now, calendar: calendar)
        }
        #expect(name(0) == "Today's dinner")
        #expect(name(1) == "Yesterday's dinner")
        #expect(name(3) == "Monday's dinner")
        #expect(name(9).hasPrefix("Dinner on "))
    }
}
