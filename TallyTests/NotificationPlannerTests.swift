import Foundation
import Testing
@testable import Tally

/// Which notifications get scheduled, and what they say (M8 Phase D).
struct NotificationPlannerTests {
    let calendar: Calendar
    /// Thu 3 Dec 2026, 10:00 in New York.
    let now: Date

    init() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/New_York")!
        cal.locale = Locale(identifier: "en_US")
        calendar = cal
        now = cal.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: 10))!
    }

    var today: Date { calendar.startOfDay(for: now) }
    func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: today)! }
    func at(_ day: Date, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day)!
    }

    var goals: DayGoals { DayGoals(kcal: 2200, protein: 150, carbs: 230, fat: 75) }

    func facts(_ change: (inout NotificationFacts) -> Void = { _ in }) -> NotificationFacts {
        var f = NotificationFacts(now: now)
        f.goalsToday = goals
        f.goalsLater = goals
        f.loggedRecently = true
        change(&f)
        return f
    }

    /// Everything off except what `change` turns on.
    func settings(_ change: (inout NotificationSettings) -> Void) -> NotificationSettings {
        var s = NotificationSettings()
        s.mealsOn = false; s.wrapUpOn = false; s.proteinOn = false; s.missedDayOn = false
        s.weighInOn = false; s.checkInOn = false; s.usualTimes = false
        change(&s)
        return s
    }

    func plan(_ s: NotificationSettings, _ f: NotificationFacts) -> [PlannedNotification] {
        NotificationPlanner.plan(s, facts: f, calendar: calendar)
    }

    // MARK: Meal reminders

    @Test func mealRemindersSkipPastTimesAndLoggedMeals() {
        let s = settings { $0.mealsOn = true }
        let f = facts { $0.loggedMeals[today] = [.lunch] }
        let todays = plan(s, f).filter { $0.kind == .meal && calendar.isDate($0.date, inSameDayAs: now) }
        // Breakfast (8:30) has passed and lunch is logged: only dinner today. Snacks are off by default.
        #expect(todays.map(\.meal) == [.dinner])
        #expect(todays.first?.date == at(today, 18, 30))
        #expect(todays.first?.title == "Dinner isn't logged yet")
        #expect(todays.first?.route == .addFood)
    }

    @Test func plansAWeekOfMealReminders() {
        let all = plan(settings { $0.mealsOn = true }, facts()).filter { $0.kind == .meal }
        // Today: lunch and dinner; then 6 days of 3 meals.
        #expect(all.count == 2 + 6 * 3)
        #expect(Set(all.map(\.id)).count == all.count)
        #expect(all.last?.date == at(day(6), 18, 30))
    }

    @Test func mealButtonsDependOnAUsualMealAndYesterday() {
        let usual = NotificationFacts.UsualMeal(id: UUID(), name: "Chipotle bowl", kcal: 812)
        let f = facts {
            $0.loggedMeals[day(-1)] = [.lunch, .dinner]
            $0.usualMeals[.lunch] = usual
        }
        let todays = plan(settings { $0.mealsOn = true }, f).filter { calendar.isDate($0.date, inSameDayAs: now) }
        let lunch = todays.first { $0.meal == .lunch }
        let dinner = todays.first { $0.meal == .dinner }
        #expect(lunch?.category == "tally.meal.usual.copy")
        #expect(lunch?.usualMealID == usual.id)
        #expect(lunch?.body == "Log Chipotle bowl (812 kcal) in one tap, or add what you had.")
        #expect(dinner?.category == "tally.meal.copy")
        #expect(dinner?.body.hasPrefix("Same as yesterday?") == true)
        // Tomorrow's "yesterday" is today, which has nothing yet.
        let tomorrowDinner = plan(settings { $0.mealsOn = true }, f)
            .first { $0.meal == .dinner && calendar.isDate($0.date, inSameDayAs: day(1)) }
        #expect(tomorrowDinner?.category == "tally.meal")
    }

    @Test func learnsUsualTimesAfterFiveDays() {
        let lunchTimes = [12, 13, 12, 12, 13].enumerated().map { i, h in at(day(-1 - i), h, 10) }
        let times = NotificationPlanner.usualTimes([.lunch: lunchTimes, .dinner: [at(day(-1), 19)]], calendar: calendar)
        // Median 12:10, plus 30 minutes.
        #expect(times[.lunch] == NotificationSettings.Time(12, 40))
        // Not enough dinners yet.
        #expect(times[.dinner] == nil)

        let s = settings { $0.mealsOn = true; $0.usualTimes = true }
        let lunch = plan(s, facts { $0.firstLogTimes = [.lunch: lunchTimes] })
            .first { $0.meal == .lunch && calendar.isDate($0.date, inSameDayAs: now) }
        #expect(lunch?.date == at(today, 12, 40))
    }

    @Test func learnedTimesStayOutOfQuietHoursButSetTimesDont() {
        let late = (1...6).map { at(day(-$0), 22, 30) }
        let learned = settings { $0.mealsOn = true; $0.usualTimes = true; $0.setMeal(.snacks, .init(on: true, time: .init(15))) }
        #expect(!plan(learned, facts { $0.firstLogTimes = [.snacks: late] }).contains { $0.meal == .snacks })

        let set = settings { $0.mealsOn = true; $0.setMeal(.snacks, .init(on: true, time: .init(22, 30))) }
        #expect(plan(set, facts()).contains { $0.meal == .snacks && $0.date == at(today, 22, 30) })
    }

    @Test func firstLogTimesTakesEachDaysEarliestEntry() {
        let logs: [(date: Date, meal: Meal)] = [(at(day(-1), 13), .lunch), (at(day(-1), 12), .lunch),
                                                 (at(day(-2), 12, 30), .lunch), (at(day(-1), 8), .breakfast)]
        let first = NotificationPlanner.firstLogTimes(logs, calendar: calendar)
        #expect(Set(first[.lunch] ?? []) == [at(day(-1), 12), at(day(-2), 12, 30)])
        #expect(first[.breakfast] == [at(day(-1), 8)])
    }

    // MARK: Wrap-up and nudges

    @Test func wrapUpSaysWhatsLeftOrOver() {
        let s = settings { $0.wrapUpOn = true }
        let under = plan(s, facts {
            $0.loggedMeals[today] = [.breakfast]
            $0.eatenToday = Nutrition(kcal: 1550, protein: 110, carbs: 150, fat: 50)
        }).first { $0.kind == .wrapUp }
        #expect(under?.date == at(today, 20))
        #expect(under?.title == "650 kcal left today")
        #expect(under?.body == "40 g protein to go. 110 of 150 g so far.")
        #expect(under?.level == .passive)

        let over = plan(s, facts {
            $0.loggedMeals[today] = [.dinner]
            $0.eatenToday = Nutrition(kcal: 2320, protein: 160, carbs: 250, fat: 90)
        }).first { $0.kind == .wrapUp }
        #expect(over?.title == "120 kcal over today")
        #expect(over?.body == "Protein goal reached: 160 g.")

        let empty = plan(s, facts()).first { $0.kind == .wrapUp }
        #expect(empty?.title == "Nothing logged today")
        #expect(plan(s, facts()).filter { $0.kind == .wrapUp }.count == 7)
    }

    @Test func proteinNudgeOnlyWhenLoggingAndUnderShare() {
        let s = settings { $0.proteinOn = true }
        let low = facts { $0.loggedMeals[today] = [.breakfast]; $0.eatenToday.protein = 40 }
        let nudge = plan(s, low).filter { $0.kind == .protein }
        #expect(nudge.count == 1)
        #expect(nudge.first?.title == "40 g protein so far")
        #expect(nudge.first?.date == at(today, 15))

        #expect(plan(s, facts { $0.loggedMeals[today] = [.breakfast]; $0.eatenToday.protein = 90 })
            .allSatisfy { $0.kind != .protein })
        #expect(plan(s, facts()).allSatisfy { $0.kind != .protein })
    }

    @Test func missedDayFiresOnceAndNeedsRecentLogging() {
        let s = settings { $0.missedDayOn = true }
        // Yesterday empty, but 9:00 today has passed: the next one is tomorrow morning, for today if it stays empty.
        let missed = plan(s, facts()).filter { $0.kind == .missedDay }
        #expect(missed.count == 1)
        #expect(missed.first?.date == at(day(1), 9))
        #expect(missed.first?.title == "Nothing logged yesterday")

        // Today logged: the next empty day is tomorrow.
        let later = plan(s, facts { $0.loggedMeals[today] = [.lunch] }).filter { $0.kind == .missedDay }
        #expect(later.first?.date == at(day(2), 9))

        #expect(plan(s, facts { $0.loggedRecently = false }).isEmpty)
    }

    // MARK: Plan

    @Test func weighInNeedsAPlanAndSkipsTodayOnceWeighed() {
        var s = settings { $0.weighInOn = true; $0.weighIn = .init(11) }
        #expect(plan(s, facts()).isEmpty)
        let withPlan = plan(s, facts { $0.hasPlan = true }).filter { $0.kind == .weighIn }
        #expect(withPlan.count == 7)
        #expect(withPlan.first?.date == at(today, 11))
        #expect(withPlan.first?.category == NotificationPlanner.Category.weighIn)

        let weighed = plan(s, facts { $0.hasPlan = true; $0.weighedInToday = true }).filter { $0.kind == .weighIn }
        #expect(weighed.first?.date == at(day(1), 11))

        // Mondays only (weekday 2): 7 Dec.
        s.weighInDays = [2]
        let mondays = plan(s, facts { $0.hasPlan = true }).filter { $0.kind == .weighIn }
        #expect(mondays.map(\.date) == [at(day(4), 11)])
    }

    @Test func checkInOnItsDayOrTheNextIfOverdue() {
        let s = settings { $0.checkInOn = true }
        let due = plan(s, facts { $0.hasPlan = true; $0.nextCheckIn = at(day(2), 7) }).filter { $0.kind == .checkIn }
        #expect(due.map(\.date) == [at(day(2), 9)])
        #expect(due.first?.route == .plan)

        // Due yesterday and today's 9:00 has passed: tomorrow.
        let overdue = plan(s, facts { $0.hasPlan = true; $0.nextCheckIn = day(-1) }).filter { $0.kind == .checkIn }
        #expect(overdue.map(\.date) == [at(day(1), 9)])

        #expect(plan(s, facts { $0.nextCheckIn = day(2) }).isEmpty)
    }

    // MARK: Limits and clocks

    @Test func neverMoreThanTheLimit() {
        var s = NotificationSettings()
        s.usualTimes = false
        s.proteinOn = true
        s.missedDayOn = true
        for meal in Meal.allCases { s.setMeal(meal, .init(on: true, time: .init(12))) }
        let all = plan(s, facts { $0.hasPlan = true; $0.nextCheckIn = day(3) })
        #expect(all.count <= NotificationPlanner.limit)
        #expect(all == all.sorted { $0.date < $1.date })
    }

    @Test func aTimeSkippedByTheClockChangeIsLeftOut() {
        // 8 Mar 2026: 2:00–3:00 doesn't exist in New York.
        let springForward = calendar.date(from: DateComponents(year: 2026, month: 3, day: 7, hour: 12))!
        var s = settings { $0.wrapUpOn = true }
        s.wrapUp = .init(2, 30)
        let f = facts { $0.now = springForward }
        let days = plan(s, f).map { calendar.component(.day, from: $0.date) }
        // 7 Mar's 2:30 has passed and 8 Mar has none: 9–13 Mar.
        #expect(days == [9, 10, 11, 12, 13])
    }

    @Test func settingsLoadWithMissingKeys() throws {
        let old = #"{"wrapUpOn":false,"wrapUp":{"hour":21,"minute":15}}"#
        let s = try JSONDecoder().decode(NotificationSettings.self, from: Data(old.utf8))
        #expect(s.wrapUpOn == false)
        #expect(s.wrapUp == .init(21, 15))
        #expect(s.mealsOn)
        #expect(s.meal(.dinner).time == .init(18, 30))
    }

    @MainActor @Test func parsesTypedWeights() {
        #expect(NotificationActions.parseNumber("182,4") == 182.4)
        #expect(NotificationActions.parseNumber(" 82.5 kg") == 82.5)
        #expect(NotificationActions.parseNumber("abc") == nil)
        #expect(NotificationActions.parseNumber("0") == nil)
    }
}
