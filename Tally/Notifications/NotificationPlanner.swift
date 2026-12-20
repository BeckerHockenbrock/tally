import Foundation

/// What the planner needs to know about the diary, read by `NotificationRefresh`.
struct NotificationFacts: Sendable {
    /// A saved meal "Log usual" would log for a meal.
    struct UsualMeal: Hashable, Sendable {
        var id: UUID
        var name: String
        var kcal: Double
    }

    var now: Date
    /// Meals with something logged, by start of day, for at least yesterday and today.
    var loggedMeals: [Date: Set<Meal>] = [:]
    /// When each meal was first logged on each day, over the last 30 days (for the usual times).
    var firstLogTimes: [Meal: [Date]] = [:]
    /// Whether anything was logged in the last 30 days: someone who stopped using Tally isn't nagged.
    var loggedRecently = false
    /// Eaten today and today's goals (with Health's calories burned when that's on).
    var eatenToday = Nutrition.zero
    var goalsToday = DayGoals(kcal: 0, protein: 0, carbs: 0, fat: 0)
    /// Goals for later days, before anything is known about them.
    var goalsLater = DayGoals(kcal: 0, protein: 0, carbs: 0, fat: 0)
    var usualMeals: [Meal: UsualMeal] = [:]
    var weighedInToday = false
    var hasPlan = false
    /// When the next weekly check-in is due (with a Plan).
    var nextCheckIn: Date?
    /// A newer grocery pack than the installed one, and when to say so.
    var packNotice: PackNotice?
}

/// The one notification about a new grocery pack: the next morning at 10 after it's first seen, once per release.
struct PackNotice: Codable, Hashable, Sendable {
    var release: String
    var date: Date

    static let key = "notifications.packNotice"

    /// The notice for `release`, remembered so it keeps its date and isn't sent again.
    static func notice(for release: String, now: Date, calendar: Calendar = .current,
                       defaults: UserDefaults = .standard) -> PackNotice? {
        if let saved = defaults.data(forKey: key).flatMap({ try? JSONDecoder().decode(PackNotice.self, from: $0) }),
           saved.release == release { return saved }
        guard let date = calendar.nextDate(after: now, matching: DateComponents(hour: 10, minute: 0),
                                           matchingPolicy: .nextTime) else { return nil }
        let new = PackNotice(release: release, date: date)
        defaults.set(try? JSONEncoder().encode(new), forKey: key)
        return new
    }
}

/// One notification to have scheduled.
struct PlannedNotification: Hashable, Sendable {
    enum Kind: String, Sendable { case meal, wrapUp, protein, missedDay, weighIn, checkIn, pack }
    enum Level: String, Sendable { case passive, active }

    var id: String
    var kind: Kind
    var date: Date
    var title: String
    var body: String
    var category: String
    var level: Level
    /// Where a tap goes.
    var route: TallyScreen
    var meal: Meal?
    /// The saved meal "Log usual" logs.
    var usualMealID: UUID?

    /// Changes when anything shown or scheduled changes, so an unchanged notification isn't replaced.
    var signature: String {
        [id, String(date.timeIntervalSinceReferenceDate), title, body, category, level.rawValue, route.rawValue,
         usualMealID?.uuidString ?? ""].joined(separator: "|")
    }
}

/// Works out every notification Tally should have scheduled, from the settings and the diary. A pure function, so
/// it's all tested without a device; `NotificationRefresh` reads the facts and applies the result.
///
/// It plans a rolling week (iOS keeps at most 64 pending). It's run again whenever the diary changes and when the
/// app comes to the front, so logging a meal cancels its reminder and the evening numbers stay current.
enum NotificationPlanner {
    static let days = 7
    static let limit = 60
    /// Learned meal times never land here. Times you set yourself always count.
    static let quietStart = NotificationSettings.Time(21, 30)
    static let quietEnd = NotificationSettings.Time(7)
    /// A learned reminder comes this long after you usually log the meal.
    static let usualDelay = 30
    /// Days of a meal needed before its usual time is used.
    static let usualMinimumDays = 5

    static func plan(_ s: NotificationSettings, facts f: NotificationFacts,
                     calendar: Calendar = .current) -> [PlannedNotification] {
        let today = calendar.startOfDay(for: f.now)
        let days = (0..<Self.days).compactMap { calendar.date(byAdding: .day, value: $0, to: today) }
        let usual = s.usualTimes ? usualTimes(f.firstLogTimes, calendar: calendar) : [:]
        var out: [PlannedNotification] = []

        for day in days {
            let isToday = day == today
            let logged = f.loggedMeals[day] ?? []
            let key = Self.key(day, calendar: calendar)

            if s.mealsOn {
                for meal in Meal.allCases where s.meal(meal).on && !logged.contains(meal) {
                    let learned = usual[meal]
                    let time = learned ?? s.meal(meal).time
                    guard learned == nil || !isQuiet(time),
                          let date = time.on(day, calendar: calendar), date > f.now else { continue }
                    let previous = calendar.date(byAdding: .day, value: -1, to: day).flatMap { f.loggedMeals[$0] } ?? []
                    out.append(mealReminder(meal, date: date, key: key, usual: f.usualMeals[meal],
                                            canCopy: previous.contains(meal)))
                }
            }

            if s.wrapUpOn, let date = s.wrapUp.on(day, calendar: calendar), date > f.now {
                let eaten = isToday ? f.eatenToday : .zero
                let goals = isToday ? f.goalsToday : f.goalsLater
                out.append(wrapUp(eaten: eaten, goals: goals, anything: !logged.isEmpty, date: date, key: key))
            }

            // Only once something's logged: an empty day gets meal reminders instead.
            if s.proteinOn, isToday, !logged.isEmpty, f.goalsToday.protein > 0,
               f.eatenToday.protein < f.goalsToday.protein * s.proteinShare,
               let date = s.protein.on(day, calendar: calendar), date > f.now {
                let left = (f.goalsToday.protein - f.eatenToday.protein).rounded()
                out.append(PlannedNotification(
                    id: "tally.protein.\(key)", kind: .protein, date: date,
                    title: "\(Int(f.eatenToday.protein.rounded())) g protein so far",
                    body: "\(Int(left)) g to go today. A protein-rich snack now makes dinner easier.",
                    category: Category.nudge, level: .passive, route: .addFood))
            }

            if s.weighInOn, f.hasPlan, s.weighInDays.contains(calendar.component(.weekday, from: day)),
               !(isToday && f.weighedInToday), let date = s.weighIn.on(day, calendar: calendar), date > f.now {
                out.append(PlannedNotification(
                    id: "tally.weighIn.\(key)", kind: .weighIn, date: date, title: "Time to weigh in",
                    body: "Before breakfast is best. Press and hold to type your weight.",
                    category: Category.weighIn, level: .active, route: .plan))
            }
        }

        if s.missedDayOn, f.loggedRecently, let missed = missedDay(s, facts: f, days: days, calendar: calendar) {
            out.append(missed)
        }

        // On the day it's due, or the first day it's still due if that's passed.
        if s.checkInOn, f.hasPlan, let due = f.nextCheckIn,
           let day = days.first(where: { $0 >= calendar.startOfDay(for: due)
                                           && (s.checkIn.on($0, calendar: calendar) ?? .distantPast) > f.now }),
           let date = s.checkIn.on(day, calendar: calendar) {
            out.append(PlannedNotification(
                id: "tally.checkIn.\(key(day, calendar: calendar))", kind: .checkIn, date: date,
                title: "Your weekly check-in is ready",
                body: "Open the Plan to see this week's calorie and macro targets.",
                category: Category.checkIn, level: .active, route: .plan))
        }

        if s.packOn, let pack = f.packNotice, pack.date > f.now {
            out.append(PlannedNotification(
                id: "tally.pack.\(pack.release)", kind: .pack, date: pack.date,
                title: "New grocery database",
                body: "Newer grocery brands and labels are ready to download in Add Food.",
                category: Category.pack, level: .passive, route: .addFood))
        }

        return Array(out.sorted { $0.date < $1.date }.prefix(limit))
    }

    /// Whether `id` is one of `day`'s reminders.
    static func isReminder(_ id: String, on day: Date, calendar: Calendar) -> Bool {
        id.hasSuffix(".\(key(day, calendar: calendar))")
    }

    // MARK: Kinds

    private static func mealReminder(_ meal: Meal, date: Date, key: String, usual: NotificationFacts.UsualMeal?,
                                     canCopy: Bool) -> PlannedNotification {
        let name = meal == .snacks ? "Snacks" : meal.title
        let body: String
        if let usual {
            body = "Log \(usual.name) (\(usual.kcal.kcalText) kcal) in one tap, or add what you had."
        } else if canCopy {
            body = "Same as yesterday? Copy it in one tap, or add what you had."
        } else {
            body = "Tap to add what you had."
        }
        return PlannedNotification(
            id: "tally.meal.\(meal.rawValue).\(key)", kind: .meal, date: date,
            title: "\(name) \(meal == .snacks ? "aren't" : "isn't") logged yet", body: body,
            category: Category.meal(usual: usual != nil, copy: canCopy), level: .active, route: .addFood,
            meal: meal, usualMealID: usual?.id)
    }

    static func wrapUp(eaten: Nutrition, goals: DayGoals, anything: Bool, date: Date, key: String) -> PlannedNotification {
        let title: String
        let body: String
        if !anything {
            title = "Nothing logged today"
            body = "Add today's food before bed to keep your week accurate."
        } else {
            let left = goals.kcal - eaten.kcal
            let protein = (goals.protein - eaten.protein).rounded()
            title = left >= 0 ? "\(left.kcalText) kcal left today" : "\(abs(left).kcalText) kcal over today"
            body = protein > 0
                ? "\(Int(protein)) g protein to go. \(Int(eaten.protein.rounded())) of \(Int(goals.protein.rounded())) g so far."
                : "Protein goal reached: \(Int(eaten.protein.rounded())) g."
        }
        return PlannedNotification(id: "tally.wrapUp.\(key)", kind: .wrapUp, date: date, title: title, body: body,
                                   category: Category.wrapUp, level: .passive, route: .today)
    }

    /// The morning after the first empty day from yesterday on: just one, so a break isn't followed by daily nags.
    private static func missedDay(_ s: NotificationSettings, facts f: NotificationFacts, days: [Date],
                                  calendar: Calendar) -> PlannedNotification? {
        guard let today = days.first, let yesterday = calendar.date(byAdding: .day, value: -1, to: today) else { return nil }
        for empty in [yesterday] + days where (f.loggedMeals[empty] ?? []).isEmpty {
            guard let next = calendar.date(byAdding: .day, value: 1, to: empty),
                  let date = s.missedDay.on(next, calendar: calendar) else { continue }
            guard date > f.now else { continue }
            return PlannedNotification(
                id: "tally.missedDay.\(key(next, calendar: calendar))", kind: .missedDay, date: date,
                title: "Nothing logged yesterday",
                body: "Add what you remember, or start fresh today.",
                category: Category.nudge, level: .passive, route: .today)
        }
        return nil
    }

    // MARK: Usual times

    /// When to remind about each meal: half an hour after the median time you first log it, rounded to 5 minutes.
    /// Needs `usualMinimumDays` days of the meal.
    static func usualTimes(_ times: [Meal: [Date]], calendar: Calendar) -> [Meal: NotificationSettings.Time] {
        var out: [Meal: NotificationSettings.Time] = [:]
        for (meal, dates) in times where dates.count >= usualMinimumDays {
            let minutes = dates.map { NotificationSettings.Time($0, calendar: calendar).minutes }.sorted()
            let n = minutes.count
            let median = n % 2 == 1 ? minutes[n / 2] : (minutes[n / 2 - 1] + minutes[n / 2]) / 2
            let rounded = Int((Double(median + usualDelay) / 5).rounded()) * 5
            out[meal] = NotificationSettings.Time(minutes: rounded)
        }
        return out
    }

    /// When each meal was first logged on each day, from (time, meal) pairs.
    static func firstLogTimes(_ logs: [(date: Date, meal: Meal)], calendar: Calendar) -> [Meal: [Date]] {
        var first: [Date: [Meal: Date]] = [:]
        for log in logs {
            let day = calendar.startOfDay(for: log.date)
            if first[day]?[log.meal].map({ log.date < $0 }) ?? true { first[day, default: [:]][log.meal] = log.date }
        }
        var out: [Meal: [Date]] = [:]
        for meals in first.values { for (meal, date) in meals { out[meal, default: []].append(date) } }
        return out
    }

    static func isQuiet(_ t: NotificationSettings.Time) -> Bool { t >= quietStart || t < quietEnd }

    // MARK: Helpers

    static func key(_ day: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: day)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// Notification categories (each has its own buttons; see `NotificationActions`).
    enum Category {
        static let wrapUp = "tally.wrapUp"
        static let nudge = "tally.nudge"
        static let weighIn = "tally.weighIn"
        static let checkIn = "tally.checkIn"
        static let pack = "tally.pack"

        static func meal(usual: Bool, copy: Bool) -> String {
            "tally.meal" + (usual ? ".usual" : "") + (copy ? ".copy" : "")
        }

        static let allMeal = [false, true].flatMap { u in [false, true].map { c in meal(usual: u, copy: c) } }
    }
}
