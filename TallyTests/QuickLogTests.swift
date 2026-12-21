import Foundation
import Testing
import SwiftData
@testable import Tally

/// The Quick log widget's queue and Undo, importing into the diary, its lists, the week and screen requests.
@MainActor
final class QuickLogTests {
    private let cal = Calendar(identifier: .gregorian)
    private let suite = "QuickLogTests-\(UUID().uuidString)"
    private let defaults: UserDefaults

    init() {
        defaults = UserDefaults(suiteName: suite)!
    }

    deinit {
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        DateComponents(calendar: cal, year: 2026, month: 12, day: day, hour: hour, minute: minute).date!
    }

    private func entry(_ name: String, kcal: Double, protein: Double = 10) -> QuickEntry {
        QuickEntry(foodSourceID: "fndds:\(name)", name: name, quantity: 1, unitLabel: "1 cup", grams: 240,
                   kcal: kcal, protein: protein, carbs: 20, fat: 5)
    }

    private func setUpLists() {
        QuickLists(byMeal: [
            Meal.lunch.rawValue: [
                QuickItem(id: "food:milk", name: "Milk", detail: "1 cup", entries: [entry("milk", kcal: 150)]),
                QuickItem(id: "meal:bowl", name: "Bowl", detail: "2 items",
                          entries: [entry("rice", kcal: 200), entry("chicken", kcal: 250, protein: 40)]),
            ],
            Meal.dinner.rawValue: [
                QuickItem(id: "food:pasta", name: "Pasta", detail: "1 cup", entries: [entry("pasta", kcal: 220)]),
            ],
        ]).save(to: defaults)
        WidgetSnapshot(day: cal.startOfDay(for: date(7, 9)), kcal: 500, eaten: .init(protein: 30, carbs: 50, fat: 20),
                       kcalGoal: 2000, macroGoals: .init(protein: 150, carbs: 200, fat: 70),
                       nextKcalGoal: 2000, nextMacroGoals: .init(protein: 150, carbs: 200, fat: 70)).save(to: defaults)
    }

    @Test func logQueuesTheFoodsAndAddsThemToToday() throws {
        setUpLists()
        #expect(QuickLog.log(itemID: "meal:bowl", now: date(7, 12), calendar: cal, defaults: defaults))
        let pending = QuickLog.pending(in: defaults)
        #expect(pending.map(\.entry.name) == ["rice", "chicken"])
        #expect(Set(pending.map(\.batch)).count == 1)
        #expect(pending.map(\.meal) == [.lunch, .lunch])
        #expect(pending[0].date < pending[1].date)
        let today = try #require(WidgetSnapshot.load(from: defaults))
        #expect(today.kcal == 950)
        #expect(today.eaten.protein == 80)
        #expect(QuickLog.undoable(at: date(7, 12, 5), in: defaults)?.name == "Bowl")
        // Gone after a while, so the widget goes back to the meal's header.
        #expect(QuickLog.undoable(at: date(7, 12, 11), in: defaults) == nil)
    }

    @Test func logFindsAFoodFromAnotherMealsList() {
        setUpLists()
        #expect(QuickLog.log(itemID: "food:pasta", now: date(7, 12), calendar: cal, defaults: defaults))
        #expect(QuickLog.pending(in: defaults).first?.meal == .lunch)
        #expect(!QuickLog.log(itemID: "food:gone", now: date(7, 12), calendar: cal, defaults: defaults))
    }

    @Test func undoTakesTheWholeTapBack() throws {
        setUpLists()
        QuickLog.log(itemID: "food:milk", now: date(7, 12), calendar: cal, defaults: defaults)
        QuickLog.log(itemID: "meal:bowl", now: date(7, 12, 1), calendar: cal, defaults: defaults)
        let bowl = try #require(QuickLog.lastAdded(in: defaults)).batch
        #expect(QuickLog.undo(batch: bowl, now: date(7, 12, 2), calendar: cal, defaults: defaults))
        #expect(QuickLog.pending(in: defaults).map(\.entry.name) == ["milk"])
        #expect(WidgetSnapshot.load(from: defaults)?.kcal == 650)
        #expect(QuickLog.lastAdded(in: defaults) == nil)
        #expect(!QuickLog.undo(batch: bowl, now: date(7, 12, 2), calendar: cal, defaults: defaults))
    }

    @Test func logOnANewDayStartsFromZero() {
        setUpLists()
        // The snapshot is from the 7th; logging on the 8th starts the day empty with the next day's goal.
        QuickLog.log(itemID: "food:milk", now: date(8, 12), calendar: cal, defaults: defaults)
        let today = WidgetSnapshot.load(from: defaults)
        #expect(today?.day == cal.startOfDay(for: date(8, 12)))
        #expect(today?.kcal == 150)
    }

    @Test func importPutsWidgetLogsInTheDiary() throws {
        setUpLists()
        QuickLog.log(itemID: "meal:bowl", now: date(7, 12), calendar: cal, defaults: defaults)
        let container = try ModelContainer(for: LogEntry.self, UserFood.self, SavedMeal.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        WidgetSync.importPending(into: context, defaults: defaults)
        let entries = try context.fetch(FetchDescriptor<LogEntry>(sortBy: [SortDescriptor(\.date)]))
        #expect(entries.map(\.name) == ["rice", "chicken"])
        #expect(entries.map(\.foodSourceID) == ["fndds:rice", "fndds:chicken"])
        #expect(entries.map(\.meal) == [.lunch, .lunch])
        #expect(entries[1].protein == 40)
        #expect(!entries[0].isQuickAdd)
        #expect(entries[0].amountDescription == "1 cup")
        #expect(QuickLog.pending(in: defaults).isEmpty)
        #expect(QuickLog.lastAdded(in: defaults) == nil)
        // Nothing left to import a second time.
        WidgetSync.importPending(into: context, defaults: defaults)
        #expect(try context.fetchCount(FetchDescriptor<LogEntry>()) == 2)
    }

    @Test func quickListsPutSavedMealsFirstThenUsualFoods() throws {
        let container = try ModelContainer(for: LogEntry.self, UserFood.self, SavedMeal.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        let now = date(7, 12)
        func log(_ name: String, _ meal: Meal, daysAgo: Int, quantity: Double = 1) -> LogEntry {
            let e = LogEntry(date: now.addingTimeInterval(Double(-daysAgo) * 86400), meal: meal, quickAdd: name,
                             nutrition: Nutrition(kcal: 100 * quantity, protein: 1, carbs: 1, fat: 1))
            e.foodSourceID = "fndds:\(name)"
            e.unitLabel = "1 cup"
            e.quantity = quantity
            context.insert(e)
            return e
        }
        let entries = [
            log("oats", .breakfast, daysAgo: 1), log("oats", .breakfast, daysAgo: 2),
            log("salad", .lunch, daysAgo: 1), log("salad", .lunch, daysAgo: 3, quantity: 2),
            log("soup", .lunch, daysAgo: 5),
            log("pasta", .dinner, daysAgo: 0),
        ]
        let bowl = SavedMeal(name: "Bowl", items: [SavedMeal.Item(entries[2])], meal: .lunch)
        let items = WidgetSync.quickLists(entries: entries, savedMeals: [bowl], now: now)
        let lunch = items.items(for: .lunch)
        #expect(lunch.map(\.id) == ["meal:\(bowl.id.uuidString)", "food:fndds:salad", "food:fndds:soup", "food:fndds:pasta"])
        // Last time's amount.
        #expect(lunch[1].entries.first?.quantity == 1)
        #expect(lunch[1].detail == "1 cup")
        #expect(items.items(for: .breakfast).first?.id == "food:fndds:oats")
        #expect(items.items(for: .dinner).count <= QuickLists.perMeal)
    }

    // MARK: Week

    @Test func weekShiftsAndTakesTodayFromTheSnapshot() {
        let start = cal.startOfDay(for: date(7, 9))
        let days = (0..<7).map { i in
            WeekSnapshot.Day(day: cal.date(byAdding: .day, value: i - 6, to: start)!, kcal: Double(1000 + i * 100),
                             goal: 2000, logged: true)
        }
        let week = WeekSnapshot(days: days, nextGoal: 1900)
        let today = WidgetSnapshot(day: start, kcal: 2500, eaten: .zero, kcalGoal: 2100, macroGoals: .zero,
                                   nextKcalGoal: 1900, nextMacroGoals: .zero)
        let same = week.on(date(7, 20), today: today, calendar: cal)
        #expect(same.days.count == 7)
        #expect(same.days.last?.kcal == 2500)
        #expect(same.days.last?.goal == 2100)

        let next = week.on(date(8, 1), today: today, calendar: cal)
        #expect(next.days.first?.day == days[1].day)
        #expect(next.days.last?.day == cal.startOfDay(for: date(8, 1)))
        #expect(next.days.last?.kcal == 0)
        #expect(next.days.last?.goal == 1900)
        #expect(next.days.last?.logged == false)
    }

    @Test func weekAverageLeavesOutEmptyDays() throws {
        let start = cal.startOfDay(for: date(7, 9))
        let week = WeekSnapshot(days: [
            .init(day: start, kcal: 2000, goal: 2100, logged: true),
            .init(day: start.addingTimeInterval(86400), kcal: 0, goal: 2100, logged: false),
            .init(day: start.addingTimeInterval(2 * 86400), kcal: 1800, goal: 1900, logged: true),
        ], nextGoal: 2000)
        let avg = try #require(week.average)
        #expect(avg.kcal == 1900)
        #expect(avg.goal == 2000)
        #expect(avg.days == 2)
        #expect(WeekSnapshot(days: [], nextGoal: 2000).average == nil)
    }

    // MARK: Meals and routes

    @Test func nextMealChange() {
        #expect(Meal.nextChange(after: date(7, 9), calendar: cal) == date(7, 11))
        #expect(Meal.nextChange(after: date(7, 11), calendar: cal) == date(7, 16))
        #expect(Meal.nextChange(after: date(7, 23), calendar: cal) == date(8, 4))
        #expect(Meal.nextChange(after: date(7, 2), calendar: cal) == date(7, 4))
    }

    @Test func routeIsTakenOnce() {
        AppRoute.request(.scan, defaults: defaults)
        let route = AppRoute.take(defaults: defaults)
        #expect(route?.screen == .scan)
        #expect(route?.meal == nil)
        #expect(AppRoute.take(defaults: defaults) == nil)
    }

    /// Widgets already on a Home Screen and scheduled notifications keep using these names.
    @Test func planScreensKeepTheirNames() {
        #expect(TallyScreen(rawValue: "week") == .week)
        #expect(TallyScreen(rawValue: "plan") == .plan)
        #expect(TallyScreen(rawValue: "expenditure") == .expenditure)
    }

    @Test func routeCarriesAMeal() {
        AppRoute.request(.addFood, meal: .dinner, defaults: defaults)
        #expect(AppRoute.take(defaults: defaults)?.meal == .dinner)
        // A later request without one doesn't inherit it.
        AppRoute.request(.addFood, defaults: defaults)
        #expect(AppRoute.take(defaults: defaults)?.meal == nil)
    }
}
