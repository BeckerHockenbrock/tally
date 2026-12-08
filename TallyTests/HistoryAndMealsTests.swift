import Foundation
import SwiftData
import Testing
@testable import Tally

/// Saved meals, day totals, weekly averages and goal percentages (M6).
@MainActor
struct HistoryAndMealsTests {
    let context: ModelContext
    let calendar: Calendar
    /// Thu 3 Dec 2026, 12:00 in New York.
    let today: Date

    init() throws {
        let container = try ModelContainer(for: LogEntry.self, UserFood.self, SavedMeal.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        context = ModelContext(container)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/New_York")!
        cal.firstWeekday = 1
        calendar = cal
        today = cal.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: 12))!
    }

    func day(_ offset: Int, hour: Int = 12) -> Date {
        let d = calendar.date(byAdding: .day, value: offset, to: today)!
        return calendar.date(bySettingHour: hour, minute: 0, second: 0, of: d)!
    }

    @discardableResult
    func log(_ name: String, grams: Double, meal: Meal, at date: Date) -> LogEntry {
        let e = LogEntry(date: date, meal: meal, food: MealCopyTests.food(name, kcalPer100: 200),
                         quantity: grams, portion: .gram)
        context.insert(e)
        return e
    }

    // MARK: Saved meals

    @Test func savesAndLogsAMealWithTheSameNumbersAndOrder() throws {
        let rice = log("White rice", grams: 150, meal: .dinner, at: day(-1, hour: 19))
        let chicken = log("Chicken", grams: 120, meal: .dinner, at: day(-1, hour: 18))
        let quick = LogEntry(date: day(-1, hour: 20), meal: .dinner, quickAdd: "Salsa",
                             nutrition: Nutrition(kcal: 20, protein: 0, carbs: 4, fat: 0))
        context.insert(quick)

        let saved = SavedMeals.save([rice, quick, chicken], name: "  My bowl ", meal: .dinner,
                                    context: context, now: day(-1, hour: 21))
        #expect(saved.name == "My bowl")
        #expect(saved.items.map(\.name) == ["Chicken", "White rice", "Salsa"])
        #expect(saved.summary == "3 items · 560 kcal")

        let logged = SavedMeals.log(saved, to: day(0), meal: .lunch, context: context, now: day(0, hour: 13),
                                    calendar: calendar)
        #expect(logged.map(\.name) == ["Chicken", "White rice", "Salsa"])
        #expect(logged.allSatisfy { $0.meal == .lunch && calendar.isDate($0.date, inSameDayAs: today) })
        #expect(zip(logged, logged.dropFirst()).allSatisfy { $0.date < $1.date })
        #expect(logged[0].kcal == chicken.kcal && logged[0].grams == 120 && logged[0].unitLabel == "g")
        #expect(logged[0].foodSourceID == chicken.foodSourceID && logged[0].brand == "Brand")
        #expect(logged[0].sodium == chicken.sodium && logged[0].fiber == chicken.fiber)
        #expect(logged[2].isQuickAdd && logged[2].kcal == 20)
        #expect(saved.meal == .lunch && saved.lastLoggedAt == day(0, hour: 13))
    }

    @Test func aLoggedSavedMealShowsAsOneRowAndCopiesStayTogether() {
        let a = log("Chicken", grams: 100, meal: .dinner, at: day(-1, hour: 18))
        let b = log("Rice", grams: 100, meal: .dinner, at: day(-1, hour: 19))
        let saved = SavedMeals.save([a, b], name: "My bowl", meal: .dinner, context: context)
        let before = log("Apple", grams: 100, meal: .lunch, at: day(0, hour: 9))
        let logged = SavedMeals.log(saved, to: day(0), meal: .lunch, context: context, now: day(0, hour: 13),
                                    calendar: calendar)
        let after = log("Cookie", grams: 50, meal: .lunch, at: day(0, hour: 15))
        #expect(Set(logged.map(\.groupID)).count == 1 && logged[0].groupID != nil)
        #expect(logged.allSatisfy { $0.groupName == "My bowl" })

        let rows = DiaryRow.rows([before] + logged + [after])
        #expect(rows.count == 3)
        guard case .group(let group) = rows[1] else { Issue.record("expected the meal as one row"); return }
        #expect(group.name == "My bowl" && group.entries.count == 2 && group.total.kcal == 400)
        #expect(rows[0].entries == [before] && rows[2].entries == [after])

        // Copied to the same meal: a second, separate group.
        let copies = MealCopy.copy(logged, to: day(0), meal: .lunch, context: context, calendar: calendar)
        #expect(Set(copies.map(\.groupID)).count == 1 && copies[0].groupID != logged[0].groupID)
        #expect(DiaryRow.rows(logged + copies).count == 2)
    }

    @Test func loggingToAnotherDayUsesTheTimeOfDay() {
        let e = log("Oats", grams: 50, meal: .breakfast, at: day(0, hour: 8))
        let saved = SavedMeals.save([e], name: "Oats", meal: .breakfast, context: context)
        let logged = SavedMeals.log(saved, to: day(-2), meal: .breakfast, context: context,
                                    now: day(0, hour: 9), calendar: calendar)
        #expect(calendar.isDate(logged[0].date, inSameDayAs: day(-2)))
        #expect(calendar.component(.hour, from: logged[0].date) == 9)
    }

    @Test func savedMealsStillLogAfterTheFoodIsEdited() {
        let e = log("Chicken", grams: 100, meal: .dinner, at: day(0))
        let saved = SavedMeals.save([e], name: "Chicken", meal: .dinner, context: context)
        e.kcal = 999
        context.delete(e)
        let logged = SavedMeals.log(saved, to: day(1), meal: .dinner, context: context, calendar: calendar)
        #expect(logged[0].kcal == 200)
    }

    @Test func editingItemsKeepsTheRest() {
        let a = log("A", grams: 100, meal: .lunch, at: day(0, hour: 12))
        let b = log("B", grams: 100, meal: .lunch, at: day(0, hour: 13))
        let saved = SavedMeals.save([a, b], name: "AB", meal: .lunch, context: context)
        saved.items.removeFirst()
        #expect(saved.items.map(\.name) == ["B"])
        #expect(saved.total.kcal == 200)
    }

    @Test func searchMatchesEveryWordOfTheName() {
        let e = log("Chicken", grams: 100, meal: .dinner, at: day(0))
        let bowl = SavedMeals.save([e], name: "My Chipotle bowl", meal: .dinner, context: context)
        let salad = SavedMeals.save([e], name: "Chicken salad", meal: .lunch, context: context)
        #expect(SavedMeals.matching([bowl, salad], query: "chip") .map(\.name) == ["My Chipotle bowl"])
        #expect(SavedMeals.matching([bowl, salad], query: "chipotle bo").map(\.name) == ["My Chipotle bowl"])
        #expect(SavedMeals.matching([bowl, salad], query: "chipotle salad").isEmpty)
        #expect(SavedMeals.matching([bowl, salad], query: "   ").isEmpty)
    }

    @Test func mealsTabListsThisMealsFirst() {
        let e = log("X", grams: 100, meal: .dinner, at: day(0))
        let dinner = SavedMeals.save([e], name: "Dinner thing", meal: .dinner, context: context, now: day(-3))
        let lunch = SavedMeals.save([e], name: "Lunch thing", meal: .lunch, context: context, now: day(-1))
        let lunch2 = SavedMeals.save([e], name: "Older lunch", meal: .lunch, context: context, now: day(-5))
        #expect(SavedMeals.sorted([dinner, lunch, lunch2], for: .dinner).map(\.name)
                == ["Dinner thing", "Lunch thing", "Older lunch"])
        #expect(SavedMeals.sorted([dinner, lunch2, lunch], for: .lunch).map(\.name)
                == ["Lunch thing", "Older lunch", "Dinner thing"])
    }

    @Test func suggestedNames() {
        let a = log("Chicken", grams: 1, meal: .dinner, at: day(0, hour: 18))
        let b = log("Rice", grams: 1, meal: .dinner, at: day(0, hour: 19))
        let c = log("Beans", grams: 1, meal: .dinner, at: day(0, hour: 20))
        #expect(SavedMeals.suggestedName([a]) == "Chicken")
        #expect(SavedMeals.suggestedName([b, a]) == "Chicken & Rice")
        #expect(SavedMeals.suggestedName([c, b, a]) == "Chicken & 2 more")
    }

    @Test func buildsAMealFromPickedFoodsWithoutLogging() throws {
        let rice = MealCopyTests.food("Rice", kcalPer100: 130)
        let cup = Portion(label: "1 cup", grams: 158)
        let a = SavedMeal.Item(food: rice, quantity: 1.5, portion: cup)
        #expect(a.grams == 237 && a.unitLabel == "1 cup" && a.quantity == 1.5)
        #expect(abs(a.kcal - 308.1) < 0.001 && abs(a.protein - 23.7) < 0.001)
        #expect(a.foodSourceID == "test:Rice" && a.brand == "Brand" && a.amountDescription == "1.5 × 1 cup")
        let b = SavedMeal.Item(quickAdd: "Salsa", nutrition: Nutrition(kcal: 20, protein: 0, carbs: 4, fat: 0))
        #expect(b.isQuickAdd && b.amountDescription == "Quick add")
        #expect(SavedMeals.suggestedName(items: [a, b]) == "Rice & Salsa")

        let saved = SavedMeals.create(name: " Bowl ", items: [a, b], meal: .lunch, context: context)
        #expect(saved.name == "Bowl" && saved.items == [a, b] && saved.meal == .lunch)
        #expect(try context.fetch(FetchDescriptor<LogEntry>()).isEmpty)
        let logged = SavedMeals.log(saved, to: day(0), meal: .lunch, context: context, calendar: calendar)
        #expect(logged.map(\.name) == ["Rice", "Salsa"])
        #expect(logged[0].grams == 237 && logged[1].isQuickAdd)
    }

    // MARK: Day totals and weekly averages

    @Test func totalsPerDayIncludeEmptyDays() {
        log("A", grams: 100, meal: .breakfast, at: day(0, hour: 0))      // midnight counts as today
        log("B", grams: 50, meal: .snacks, at: day(-1, hour: 23))
        log("C", grams: 100, meal: .lunch, at: day(-1, hour: 12))
        let days = DiaryStats.days(from: day(-2), count: 3, context: context, calendar: calendar)
        #expect(days.map(\.entries) == [0, 2, 1])
        #expect(days.map(\.total.kcal) == [0, 300, 200])
        #expect(days[0].date == calendar.startOfDay(for: day(-2)))
    }

    @Test func weeklyAverageLeavesOutEmptyDays() {
        log("A", grams: 1000, meal: .dinner, at: day(-1))   // 2000 kcal
        log("B", grams: 1200, meal: .dinner, at: day(-3))   // 2400 kcal
        let start = DiaryStats.weekStart(today, calendar: calendar)
        let days = DiaryStats.days(from: start, count: 7, context: context, calendar: calendar)
        let avg = DiaryStats.average(days)
        #expect(avg.loggedDays == 2 && avg.days == 7)
        #expect(avg.average.kcal == 2200)
        #expect(avg.average.protein == 110)
        #expect(avg.average.sodium == 3300)
        #expect(DiaryStats.average([]).loggedDays == 0)
        #expect(DiaryStats.average([]).average.kcal == 0)
    }

    @Test func streakCountsDaysInARowAndWaitsForToday() {
        let start = { (offset: Int) in calendar.startOfDay(for: day(offset)) }
        // Today logged, plus the two days before, then a gap.
        #expect(DiaryStats.streak(loggedDays: [start(0), start(-1), start(-2), start(-4)], today: today, calendar: calendar) == 3)
        // Nothing yet today: yesterday's streak still stands.
        #expect(DiaryStats.streak(loggedDays: [start(-1), start(-2)], today: today, calendar: calendar) == 2)
        // Nothing yesterday or today: the streak is over.
        #expect(DiaryStats.streak(loggedDays: [start(-2), start(-3)], today: today, calendar: calendar) == 0)
        #expect(DiaryStats.streak(loggedDays: [], today: today, calendar: calendar) == 0)
    }

    @Test func weekStartsOnTheCalendarsFirstWeekday() {
        // Thu 3 Dec 2026 → Sun 29 Nov (US), Mon 30 Nov (ISO).
        #expect(DiaryStats.weekStart(today, calendar: calendar)
                == calendar.date(from: DateComponents(year: 2026, month: 11, day: 29)))
        var iso = calendar
        iso.firstWeekday = 2
        #expect(DiaryStats.weekStart(today, calendar: iso)
                == iso.date(from: DateComponents(year: 2026, month: 11, day: 30)))
        let week = DiaryStats.week(today, calendar: calendar)
        #expect(week.count == 7)
        #expect(calendar.component(.day, from: week[6]) == 5)
    }

    // MARK: Goals

    @Test func goalPercentagesRoundTrip() {
        #expect(Goals.grams(percent: 30, kcalPerGram: 4, of: 2000) == 150)
        #expect(Goals.grams(percent: 30, kcalPerGram: 9, of: 2000) == 67)
        #expect(Goals.grams(percent: -5, kcalPerGram: 4, of: 2000) == 0)
        #expect(Goals.percent(grams: 150, kcalPerGram: 4, of: 2000) == 30)
        #expect(Goals.percent(grams: 150, kcalPerGram: 4, of: 0) == 0)
        #expect(Goals.kcal(protein: 150, carbs: 200, fat: 67) == 2003)
    }
}
