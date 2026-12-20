import Foundation

/// Which reminders are on and when. Stored as JSON under `key` (read with `@AppStorage` and `Stored`).
/// Nothing is sent until notifications are allowed; turning one on in Settings asks for permission.
struct NotificationSettings: Codable, Hashable, Sendable {
    /// A time of day.
    struct Time: Codable, Hashable, Sendable, Comparable {
        var hour: Int
        var minute: Int

        init(_ hour: Int, _ minute: Int = 0) {
            self.hour = hour
            self.minute = minute
        }

        init(minutes: Int) {
            let m = ((minutes % 1440) + 1440) % 1440
            self.init(m / 60, m % 60)
        }

        var minutes: Int { hour * 60 + minute }

        static func < (a: Time, b: Time) -> Bool { a.minutes < b.minutes }

        /// This time on `day`; nil when the clock skips it (a DST change).
        func on(_ day: Date, calendar: Calendar) -> Date? {
            guard let d = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day),
                  calendar.isDate(d, inSameDayAs: day), Time(d, calendar: calendar) == self else { return nil }
            return d
        }

        func date(on day: Date = .now, calendar: Calendar = .current) -> Date {
            on(day, calendar: calendar) ?? day
        }

        init(_ date: Date, calendar: Calendar = .current) {
            let c = calendar.dateComponents([.hour, .minute], from: date)
            self.init(c.hour ?? 0, c.minute ?? 0)
        }
    }

    struct MealReminder: Codable, Hashable, Sendable {
        var on: Bool
        var time: Time
    }

    /// Reminders for meals still empty, keyed by `Meal.rawValue`.
    var mealsOn = true
    var meals: [String: MealReminder] = [
        Meal.breakfast.rawValue: MealReminder(on: true, time: Time(8, 30)),
        Meal.lunch.rawValue: MealReminder(on: true, time: Time(12, 30)),
        Meal.dinner.rawValue: MealReminder(on: true, time: Time(18, 30)),
        Meal.snacks.rawValue: MealReminder(on: false, time: Time(15, 30)),
    ]
    /// Remind at the time you usually log each meal (learned from the diary) instead of the set times.
    var usualTimes = true

    var wrapUpOn = true
    var wrapUp = Time(20)

    var proteinOn = false
    var protein = Time(15)
    /// Nudge when protein so far is under this share of the day's goal.
    var proteinShare = 0.5

    var missedDayOn = false
    var missedDay = Time(9)

    /// Only with a Plan.
    var weighInOn = true
    var weighIn = Time(7, 30)
    /// Calendar weekdays, 1 = Sunday.
    var weighInDays: Set<Int> = Set(1...7)

    /// Only with a Plan.
    var checkInOn = true
    var checkIn = Time(9)

    /// A new grocery database is out (only with one installed).
    var packOn = true

    static let key = "notifications.settings"

    func meal(_ meal: Meal) -> MealReminder {
        meals[meal.rawValue] ?? Self().meals[meal.rawValue]!
    }

    mutating func setMeal(_ meal: Meal, _ reminder: MealReminder) {
        meals[meal.rawValue] = reminder
    }

    static func load(from defaults: UserDefaults = .standard) -> NotificationSettings {
        Stored<NotificationSettings>(rawValue: defaults.string(forKey: key) ?? "").value ?? NotificationSettings()
    }

    /// Anything on at all, so the app knows whether to ask for permission.
    var anyOn: Bool {
        (mealsOn && Meal.allCases.contains { meal($0).on }) || wrapUpOn || proteinOn || missedDayOn || weighInOn || checkInOn || packOn
    }
}

extension NotificationSettings {
    private enum CodingKeys: String, CodingKey {
        case mealsOn, meals, usualTimes, wrapUpOn, wrapUp, proteinOn, protein, proteinShare, missedDayOn, missedDay,
             weighInOn, weighIn, weighInDays, checkInOn, checkIn, packOn
    }

    /// Missing keys keep their defaults, so settings saved by an older version still load.
    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, into value: inout T) {
            if let v = try? c.decodeIfPresent(T.self, forKey: key) { value = v }
        }
        read(.mealsOn, into: &mealsOn)
        read(.meals, into: &meals)
        read(.usualTimes, into: &usualTimes)
        read(.wrapUpOn, into: &wrapUpOn)
        read(.wrapUp, into: &wrapUp)
        read(.proteinOn, into: &proteinOn)
        read(.protein, into: &protein)
        read(.proteinShare, into: &proteinShare)
        read(.missedDayOn, into: &missedDayOn)
        read(.missedDay, into: &missedDay)
        read(.weighInOn, into: &weighInOn)
        read(.weighIn, into: &weighIn)
        read(.weighInDays, into: &weighInDays)
        read(.checkInOn, into: &checkInOn)
        read(.checkIn, into: &checkIn)
        read(.packOn, into: &packOn)
    }
}
