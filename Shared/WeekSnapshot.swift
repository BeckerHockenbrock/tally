import Foundation

/// The last 7 days for the This week widget: calories and each day's goal. The app writes it; the widget
/// takes today's bar from `WidgetSnapshot`, which a Quick log tap keeps current.
struct WeekSnapshot: Codable, Equatable, Sendable {
    struct Day: Codable, Equatable, Sendable, Identifiable {
        var day: Date
        var kcal: Double
        var goal: Double
        var logged: Bool
        var id: Date { day }
    }

    /// Oldest first, ending with the day it was written.
    var days: [Day]
    /// The goal for days after it was written, with nothing logged yet.
    var nextGoal: Double

    static let key = "widget.week"
    static let kind = "ThisWeek"
    static let length = 7

    /// The 7 days ending on `date`'s day, with `today` (the Calories left numbers) as the last one.
    func on(_ date: Date, today: WidgetSnapshot?, calendar: Calendar = .current) -> WeekSnapshot {
        let end = calendar.startOfDay(for: date)
        let known = Dictionary(days.map { ($0.day, $0) }, uniquingKeysWith: { a, _ in a })
        var out = (0..<Self.length).reversed().compactMap { back -> Day? in
            guard let d = calendar.date(byAdding: .day, value: -back, to: end) else { return nil }
            return known[d] ?? Day(day: d, kcal: 0, goal: nextGoal, logged: false)
        }
        if let today = today?.on(date, calendar: calendar), today.day == end, !out.isEmpty {
            out[out.count - 1] = Day(day: end, kcal: today.kcal, goal: today.kcalGoal,
                                     logged: today.kcal > 0 || out[out.count - 1].logged)
        }
        return WeekSnapshot(days: out, nextGoal: nextGoal)
    }

    /// Averages over the days with something logged, like the Week screen. Nil with nothing logged.
    var average: (kcal: Double, goal: Double, days: Int)? {
        let logged = days.filter(\.logged)
        guard !logged.isEmpty else { return nil }
        let n = Double(logged.count)
        return (logged.map(\.kcal).reduce(0, +) / n, logged.map(\.goal).reduce(0, +) / n, logged.count)
    }

    static func load(from defaults: UserDefaults = AppGroup.defaults) -> WeekSnapshot? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(WeekSnapshot.self, from: $0) }
    }

    @discardableResult
    func save(to defaults: UserDefaults = AppGroup.defaults) -> Bool {
        guard Self.load(from: defaults) != self, let data = try? JSONEncoder().encode(self) else { return false }
        defaults.set(data, forKey: Self.key)
        return true
    }

    static func sample(calendar: Calendar = .current) -> WeekSnapshot {
        let today = calendar.startOfDay(for: .now)
        let kcal: [Double] = [2010, 2380, 1890, 0, 2140, 1960, 1420]
        let days = kcal.enumerated().map { i, k in
            Day(day: calendar.date(byAdding: .day, value: i - 6, to: today)!, kcal: k, goal: 2050, logged: k > 0)
        }
        return WeekSnapshot(days: days, nextGoal: 2050)
    }
}
