import Foundation
import SwiftData

/// Copies a meal's entries to another day and meal ("Copy yesterday's dinner"). Each copy keeps the
/// entry's own numbers, so it copies correctly even if the food was edited or deleted since.
@MainActor
enum MealCopy {
    /// The entries of `meal` on `day`, oldest first.
    static func entries(on day: Date, meal: Meal, context: ModelContext,
                        calendar: Calendar = .current) -> [LogEntry] {
        let all = (try? context.fetch(LogEntry.day(day, calendar: calendar))) ?? []
        return all.filter { $0.meal == meal }
    }

    /// Copies `entries` to `meal` on `day` and returns the copies, in the same order.
    /// Each copy keeps its entry's time of day, so the order holds and a copied breakfast still reads as morning.
    @discardableResult
    static func copy(_ entries: [LogEntry], to day: Date, meal: Meal, context: ModelContext,
                     now: Date = .now, calendar: Calendar = .current) -> [LogEntry] {
        let target = calendar.startOfDay(for: day)
        var previous: Date?
        // A copied saved meal stays together, as its own group (so copying lunch to lunch doesn't merge two).
        var groups: [UUID: UUID] = [:]
        return entries.sorted { $0.date < $1.date }.map { entry in
            var date = sameTime(as: entry.date, on: target, calendar: calendar)
                ?? LogEntry.timestamp(on: target, now: now, calendar: calendar)
            // A time skipped by a clock change can land out of order; keep them in sequence.
            if let previous, date <= previous { date = previous.addingTimeInterval(1) }
            previous = date
            let copy = LogEntry(copying: entry, date: date, meal: meal)
            if let old = entry.groupID {
                copy.groupID = groups[old] ?? UUID()
                groups[old] = copy.groupID
            }
            context.insert(copy)
            return copy
        }
    }

    private static func sameTime(as date: Date, on day: Date, calendar: Calendar) -> Date? {
        let t = calendar.dateComponents([.hour, .minute, .second], from: date)
        guard let d = calendar.date(bySettingHour: t.hour ?? 12, minute: t.minute ?? 0, second: t.second ?? 0, of: day),
              calendar.isDate(d, inSameDayAs: day) else { return nil }
        return d
    }

    /// "3 items · 640 kcal"
    static func summary(_ entries: [LogEntry]) -> String {
        let kcal = Int(entries.reduce(0) { $0 + $1.nutrition.kcal })
        let items = entries.count == 1 ? "1 item" : "\(entries.count) items"
        return "\(items) · \(kcal) kcal"
    }
}
