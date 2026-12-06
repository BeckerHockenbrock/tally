import Foundation
import Testing
@testable import Tally

/// The day's calorie goal from Apple Health: fixed, plus exercise, or maintenance.
struct CalorieGoalTests {
    let calendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/New_York")!
        return cal
    }()

    func day(_ offset: Int, hour: Int = 0) -> Date {
        let base = calendar.date(from: DateComponents(year: 2026, month: 12, day: 4))!
        let d = calendar.date(byAdding: .day, value: offset, to: base)!
        return calendar.date(byAdding: .hour, value: hour, to: d)!
    }

    @Test func goalPerMode() {
        let b = Burned(active: 400, resting: 1800)
        #expect(CalorieGoal.goal(fixed: 2200, burned: b, mode: .fixed) == 2200)
        #expect(CalorieGoal.goal(fixed: 2200, burned: b, mode: .plusExercise) == 2600)
        #expect(CalorieGoal.goal(fixed: 2200, burned: b, mode: .maintenance(adjust: 0)) == 2200)
        #expect(CalorieGoal.goal(fixed: 2200, burned: Burned(active: 450, resting: 1800), mode: .maintenance(adjust: 0)) == 2250)
    }

    @Test func maintenanceWithoutRestingFallsBackToTheGoal() {
        #expect(CalorieGoal.goal(fixed: 2200, burned: Burned(active: 300, resting: nil), mode: .maintenance(adjust: 0)) == 2200)
        #expect(CalorieGoal.goal(fixed: 2200, burned: nil, mode: .maintenance(adjust: 0)) == 2200)
        #expect(!CalorieGoal.usesHealth(burned: Burned(active: 300, resting: nil), mode: .maintenance(adjust: 0)))
        #expect(CalorieGoal.goal(fixed: 2200, burned: Burned(active: nil, resting: 1700), mode: .maintenance(adjust: 0)) == 1700)
    }

    @Test func adjustmentMovesTheGoalFromMaintenance() {
        let b = Burned(active: 400, resting: 1800)
        #expect(CalorieGoal.goal(fixed: 2200, burned: b, mode: .maintenance(adjust: -500)) == 1700)
        #expect(CalorieGoal.goal(fixed: 2200, burned: b, mode: .maintenance(adjust: 250)) == 2450)
        // Without resting calories the fixed goal is used as is: it's already the target.
        #expect(CalorieGoal.goal(fixed: 2200, burned: Burned(active: 400, resting: nil), mode: .maintenance(adjust: -500)) == 2200)
        // Never below zero.
        #expect(CalorieGoal.goal(fixed: 2200, burned: Burned(active: nil, resting: 300), mode: .maintenance(adjust: -1000)) == 0)
    }

    @Test func describesTheAdjustment() {
        #expect(CalorieGoal.describe(adjust: 0) == "Maintenance")
        #expect(CalorieGoal.describe(adjust: -500) == "500 kcal under maintenance")
        #expect(CalorieGoal.describe(adjust: 1000) == "1,000 kcal over maintenance")
        #expect(CalorieGoal.weeklyChange(adjust: 0) == nil)
        // 500 a day for a week is about 3,500 kcal: roughly 0.45 kg (1 lb).
        let kg = CalorieGoal.weeklyChange(adjust: -500)!.converted(to: .kilograms).value
        #expect(abs(kg - 0.4545) < 0.001)
    }

    @Test func togglesPickTheMode() {
        #expect(CalorieGoal.mode(maintenance: true, addExercise: true) == .maintenance(adjust: 0))
        #expect(CalorieGoal.mode(maintenance: true, addExercise: false, adjust: -500) == .maintenance(adjust: -500))
        // The adjustment only applies to maintenance.
        #expect(CalorieGoal.mode(maintenance: false, addExercise: true, adjust: -500) == .plusExercise)
        #expect(CalorieGoal.mode(maintenance: false, addExercise: true) == .plusExercise)
        #expect(CalorieGoal.mode(maintenance: false, addExercise: false) == .fixed)
    }

    @Test func todayUsesAUsualFullDayOfResting() {
        // 9 a.m.: 600 recorded so far, last week averaged 1,800 a day.
        let r = CalorieGoal.restingForToday(soFar: 600, history: [1700, 1900, 0], elapsed: 9 * 3600, dayLength: 86_400)
        #expect(r == 1800)
        // A day already past the usual amount keeps what's recorded.
        #expect(CalorieGoal.restingForToday(soFar: 1950, history: [1800], elapsed: 23 * 3600, dayLength: 86_400) == 1950)
    }

    @Test func todayWithoutHistoryScalesWhatsRecorded() {
        #expect(CalorieGoal.restingForToday(soFar: 450, history: [], elapsed: 6 * 3600, dayLength: 86_400) == 1800)
        // Too early to tell, or nothing recorded: no resting figure (the fixed goal is used).
        #expect(CalorieGoal.restingForToday(soFar: 100, history: [], elapsed: 2 * 3600, dayLength: 86_400) == nil)
        #expect(CalorieGoal.restingForToday(soFar: nil, history: [], elapsed: 12 * 3600, dayLength: 86_400) == nil)
    }

    @Test func burnedPerDay() {
        let now = day(0, hour: 12)
        var resting: [Date: Double] = [:]
        for i in 1...7 { resting[day(-i)] = 1800 }
        resting[day(0)] = 900
        let active = [day(-1): 500.0, day(0): 250]
        let out = CalorieGoal.burned(days: [day(-1), day(0), day(1)], active: active, resting: resting,
                                     now: now, calendar: calendar)
        #expect(out[day(-1)] == Burned(active: 500, resting: 1800))
        #expect(out[day(0)] == Burned(active: 250, resting: 1800))
        #expect(out[day(1)] == nil)
        #expect(out[day(0)]?.total == 2050)
    }
}
