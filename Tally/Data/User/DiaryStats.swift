import Foundation
import SwiftData

/// Day totals and weekly averages, read from the diary.
enum DiaryStats {
    /// One day's totals. `entries` is 0 for a day with nothing logged.
    struct Day: Identifiable, Hashable, Sendable {
        let date: Date
        var total: Nutrition
        var entries: Int
        var id: Date { date }
        var isLogged: Bool { entries > 0 }
    }

    /// Averages over the days of a range that have something logged. Empty days are left out, so a
    /// forgotten day doesn't drag the average down.
    struct Average: Hashable, Sendable {
        let average: Nutrition
        let loggedDays: Int
        let days: Int
    }

    /// Totals per day (keyed by the start of the day) for entries in `[start, end)`.
    static func totals(_ entries: [LogEntry], calendar: Calendar = .current) -> [Date: Day] {
        var out: [Date: Day] = [:]
        for e in entries {
            let d = calendar.startOfDay(for: e.date)
            var day = out[d] ?? Day(date: d, total: .zero, entries: 0)
            day.total = day.total + e.nutrition
            day.entries += 1
            out[d] = day
        }
        return out
    }

    @MainActor
    static func days(from start: Date, count: Int, context: ModelContext, calendar: Calendar = .current) -> [Day] {
        let first = calendar.startOfDay(for: start)
        guard let end = calendar.date(byAdding: .day, value: count, to: first) else { return [] }
        let d = FetchDescriptor<LogEntry>(predicate: #Predicate { $0.date >= first && $0.date < end })
        return days(from: first, count: count, entries: (try? context.fetch(d)) ?? [], calendar: calendar)
    }

    /// Every day of the range, in order, with empty days included.
    static func days(from start: Date, count: Int, entries: [LogEntry], calendar: Calendar = .current) -> [Day] {
        let byDay = totals(entries, calendar: calendar)
        let first = calendar.startOfDay(for: start)
        return (0..<count).compactMap { i in
            calendar.date(byAdding: .day, value: i, to: first).map { byDay[$0] ?? Day(date: $0, total: .zero, entries: 0) }
        }
    }

    static func average(_ days: [Day]) -> Average {
        let logged = days.filter(\.isLogged)
        let sum = logged.reduce(Nutrition.zero) { $0 + $1.total }
        let n = Double(max(1, logged.count))
        let avg = Nutrition(kcal: sum.kcal / n, protein: sum.protein / n, carbs: sum.carbs / n, fat: sum.fat / n,
                            fiber: sum.fiber.map { $0 / n }, sugar: sum.sugar.map { $0 / n },
                            sodium: sum.sodium.map { $0 / n })
        return Average(average: avg, loggedDays: logged.count, days: days.count)
    }

    /// Days in a row with something logged, up to today. Today not logged yet doesn't break the streak:
    /// it counts back from yesterday until the day is over.
    static func streak(loggedDays: Set<Date>, today: Date = .now, calendar: Calendar = .current) -> Int {
        var d = calendar.startOfDay(for: today)
        if !loggedDays.contains(d), let yesterday = calendar.date(byAdding: .day, value: -1, to: d) { d = yesterday }
        var n = 0
        while loggedDays.contains(d), let before = calendar.date(byAdding: .day, value: -1, to: d) {
            n += 1
            d = before
        }
        return n
    }

    /// The first day of the week holding `date`, by the calendar's first weekday (Sunday in the US).
    static func weekStart(_ date: Date, calendar: Calendar = .current) -> Date {
        calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? calendar.startOfDay(for: date)
    }

    /// The seven days of the week holding `date`.
    static func week(_ date: Date, calendar: Calendar = .current) -> [Date] {
        let start = weekStart(date, calendar: calendar)
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
    }

    /// "Nov 29 – Dec 5", or "Dec 27, 2026 – Jan 2, 2027" across a year.
    static func rangeTitle(_ start: Date, days: Int = 7, calendar: Calendar = .current) -> String {
        let end = calendar.date(byAdding: .day, value: days - 1, to: start) ?? start
        let sameYear = calendar.component(.year, from: start) == calendar.component(.year, from: end)
        let thisYear = calendar.component(.year, from: end) == calendar.component(.year, from: .now)
        let short = Date.FormatStyle.dateTime.month(.abbreviated).day()
        let long = short.year()
        if sameYear {
            let f = thisYear ? short : long
            return "\(start.formatted(short)) – \(end.formatted(f))"
        }
        return "\(start.formatted(long)) – \(end.formatted(long))"
    }
}
