import Foundation
import SwiftData
import Testing
@testable import Tally

/// "Copy yesterday's dinner" and friends.
@MainActor
struct MealCopyTests {
    let context: ModelContext
    let calendar: Calendar
    /// Thu 3 Dec 2026, 12:00 in New York.
    let today: Date
    var yesterday: Date { calendar.date(byAdding: .day, value: -1, to: today)! }

    init() throws {
        let container = try ModelContainer(for: LogEntry.self, UserFood.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        context = ModelContext(container)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/New_York")!
        calendar = cal
        today = cal.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: 12))!
    }

    func at(_ day: Date, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day)!
    }

    static func food(_ name: String, kcalPer100 kcal: Double) -> FoodDetail {
        let summary = FoodSummary(id: 0, sourceID: "test:\(name)", name: name, brand: "Brand", kind: "test",
                                  source: "test", kcal: kcal, protein: 10, carbs: 20, fat: 5,
                                  defaultPortion: nil, servingOnly: false)
        return FoodDetail(summary: summary, fiber: 2, sugar: nil, sodium: 300, portions: [.gram, .ounce], dataYear: nil)
    }

    @discardableResult
    func log(_ name: String, grams: Double, meal: Meal, at date: Date) -> LogEntry {
        let e = LogEntry(date: date, meal: meal, food: Self.food(name, kcalPer100: 200), quantity: grams, portion: .gram)
        context.insert(e)
        return e
    }

    @Test func copiesAMealWithItsNumbersAndOrder() throws {
        log("Rice", grams: 150, meal: .dinner, at: at(yesterday, 19, 5))
        log("Salmon", grams: 120, meal: .dinner, at: at(yesterday, 19, 0))
        log("Toast", grams: 60, meal: .breakfast, at: at(yesterday, 8))
        let quick = LogEntry(date: at(yesterday, 19, 10), meal: .dinner, quickAdd: "Wine",
                             nutrition: Nutrition(kcal: 125, protein: 0, carbs: 4, fat: 0))
        context.insert(quick)

        let dinner = MealCopy.entries(on: yesterday, meal: .dinner, context: context, calendar: calendar)
        #expect(dinner.map(\.name) == ["Salmon", "Rice", "Wine"])
        #expect(MealCopy.summary(dinner) == "3 items · 665 kcal")

        let copies = MealCopy.copy(dinner, to: today, meal: .dinner, context: context, now: today, calendar: calendar)
        #expect(copies.map(\.name) == ["Salmon", "Rice", "Wine"])
        #expect(copies.map(\.date) == [at(today, 19, 0), at(today, 19, 5), at(today, 19, 10)],
                "each copy keeps its time of day")
        let rice = copies[1]
        #expect(rice.meal == .dinner && rice.quantity == 150 && rice.unitLabel == "g")
        #expect(rice.kcal == 300 && rice.protein == 15 && rice.fiber == 3 && rice.sodium == 450 && rice.sugar == nil)
        #expect(rice.brand == "Brand" && rice.foodSourceID == "test:Rice")
        #expect(copies[2].isQuickAdd && copies[2].kcal == 125)

        let todays = MealCopy.entries(on: today, meal: .dinner, context: context, calendar: calendar)
        #expect(todays.count == 3)
        #expect(MealCopy.entries(on: today, meal: .breakfast, context: context, calendar: calendar).isEmpty)
        #expect(MealCopy.entries(on: yesterday, meal: .dinner, context: context, calendar: calendar).count == 3,
                "the original stays")
    }

    @Test func copiesAreIndependentOfTheOriginal() throws {
        let original = log("Oats", grams: 80, meal: .breakfast, at: at(yesterday, 7, 30))
        let copy = try #require(MealCopy.copy([original], to: today, meal: .lunch, context: context,
                                              now: today, calendar: calendar).first)
        #expect(copy.meal == .lunch)
        #expect(copy.id != original.id)
        copy.quantity = 40
        context.delete(copy)  // what Undo does
        #expect(original.quantity == 80)
        #expect(MealCopy.entries(on: yesterday, meal: .breakfast, context: context, calendar: calendar).count == 1)
        #expect(MealCopy.entries(on: today, meal: .lunch, context: context, calendar: calendar).isEmpty)
    }

    @Test func dayBoundariesAreTheLocalDay() throws {
        log("Late snack", grams: 30, meal: .snacks, at: at(yesterday, 23, 50))
        log("After midnight", grams: 30, meal: .snacks, at: at(today, 0, 10))
        let snacks = MealCopy.entries(on: yesterday, meal: .snacks, context: context, calendar: calendar)
        #expect(snacks.map(\.name) == ["Late snack"])
        let copy = try #require(MealCopy.copy(snacks, to: today, meal: .snacks, context: context,
                                              now: today, calendar: calendar).first)
        #expect(copy.date == at(today, 23, 50))
        #expect(calendar.isDate(copy.date, inSameDayAs: today))
    }

    @Test func aTimeSkippedByTheClockChangeStaysOnThatDay() throws {
        // 8 Mar 2026: New York clocks jump from 2:00 to 3:00.
        let springForward = calendar.date(from: DateComponents(year: 2026, month: 3, day: 8))!
        let a = log("Bottle", grams: 100, meal: .snacks, at: at(yesterday, 2, 30))
        let b = log("Cracker", grams: 10, meal: .snacks, at: at(yesterday, 2, 40))
        let copies = MealCopy.copy([a, b], to: springForward, meal: .snacks, context: context,
                                   now: today, calendar: calendar)
        #expect(copies.allSatisfy { calendar.isDate($0.date, inSameDayAs: springForward) })
        #expect(copies[0].date < copies[1].date, "still in order")
    }
}
