import Foundation
import HealthKit
import Testing
@testable import Tally

/// Apple Health's numbers on the Expenditure tab: the average burn, the comparison with the learned number, workouts.
struct ActivitySummaryTests {
    let calendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/New_York")!
        return cal
    }()

    func day(_ offset: Int) -> Date {
        let base = calendar.date(from: DateComponents(year: 2026, month: 12, day: 20))!
        return calendar.date(byAdding: .day, value: offset, to: base)!
    }

    @Test func averageCountsOnlyDaysWithResting() {
        var days = (0..<20).map { ActivityDay(date: day(-30 + $0), resting: 1800, active: 400, steps: 8000) }
        // The watch was off: no resting, a little active from the phone. It doesn't drag the average down.
        days.append(ActivityDay(date: day(-5), resting: nil, active: 50, steps: 2000))
        // Today isn't over, so it's outside the window.
        days.append(ActivityDay(date: day(0), resting: 900, active: 100, steps: 3000))
        let window = ActivitySummary.window(now: day(0).addingTimeInterval(15 * 3600), calendar: calendar)
        #expect(window == day(-30)..<day(0))
        #expect(ActivitySummary.averageBurn(days, in: window) == 2200)
    }

    @Test func averageNeedsEnoughDays() {
        let window = day(-30)..<day(0)
        let days = (0..<(ActivitySummary.minDays - 1)).map { ActivityDay(date: day(-$0 - 1), resting: 1800, active: 300) }
        #expect(ActivitySummary.averageBurn(days, in: window) == nil)
        let more = days + [ActivityDay(date: day(-20), resting: 1800, active: nil)]
        #expect(ActivitySummary.averageBurn(more, in: window) == 1800 + 300 * 13 / 14.0)
    }

    @Test func comparesWithTheLearnedNumber() {
        #expect(ActivitySummary.compare(health: 2650, learned: 2600) == .matches)
        #expect(ActivitySummary.compare(health: 2860, learned: 2600) == .higher(0.1))
        #expect(ActivitySummary.compare(health: 2340, learned: 2600) == .lower(0.1))
    }

    @Test func workoutNamesAndDurations() {
        #expect(ActivitySummary.durationText(1800) == "30 min")
        #expect(ActivitySummary.durationText(3600) == "1 h")
        #expect(ActivitySummary.durationText(5700) == "1 h 35 min")
        #expect(WorkoutRecord.Kind(.running).name == "Run")
        #expect(WorkoutRecord.Kind(.traditionalStrengthTraining).symbol == "dumbbell.fill")
        #expect(WorkoutRecord.Kind(.archery).name == "Workout")
    }

    @Test func activeByWeekday() {
        // Dec 20, 2026 is a Sunday. Two Saturdays at 600 and 800, a Monday at 300, a Tuesday with no active.
        let days = [ActivityDay(date: day(-1), resting: 1800, active: 600),
                    ActivityDay(date: day(-8), resting: 1800, active: 800),
                    ActivityDay(date: day(-6), resting: 1800, active: 300),
                    ActivityDay(date: day(-5), resting: 1800, active: nil)]
        let week = ActivitySummary.weekdayActive(days, in: day(-30)..<day(0), calendar: calendar)
        #expect(week.map(\.weekday) == [1, 2, 3, 4, 5, 6, 7])
        #expect(week[6].average == 700)
        #expect(week[1].average == 300)
        #expect(week[2].average == nil)
    }

    @Test func averageStepsSkipsEmptyDays() {
        let days = [ActivityDay(date: day(-1), steps: 8000), ActivityDay(date: day(-2), steps: 0),
                    ActivityDay(date: day(-3), steps: 10000), ActivityDay(date: day(-4))]
        #expect(ActivitySummary.averageSteps(days, in: day(-30)..<day(0)) == 9000)
        #expect(ActivitySummary.averageSteps([], in: day(-30)..<day(0)) == nil)
    }

    @Test func workoutMixGroupsTheRest() {
        func w(_ name: String, _ minutes: Double, _ kcal: Double?) -> WorkoutRecord {
            WorkoutRecord(id: UUID(), start: day(-1), duration: minutes * 60, kcal: kcal, kind: .init(name: name, symbol: "x"))
        }
        let mix = ActivitySummary.workoutMix([w("Run", 30, 300), w("Run", 40, 400), w("Walk", 50, 150),
                                              w("Yoga", 20, nil), w("Swim", 10, 100), w("Row", 5, 50)], limit: 3)
        #expect(mix.map(\.name) == ["Run", "Walk", "Other"])
        #expect(mix[0].count == 2 && mix[0].duration == 70 * 60 && mix[0].kcal == 700)
        #expect(mix[2].count == 3 && mix[2].duration == 35 * 60 && mix[2].kcal == 150)
    }
}
