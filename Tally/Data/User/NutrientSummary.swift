import Foundation
import SwiftData

/// One nutrient against its target, for the Nutrients card and screen.
struct NutrientStatus: Identifiable, Hashable, Sendable {
    let nutrient: Micronutrient
    let amount: Double
    /// The Daily Value, or the caffeine limit you set.
    let target: Double

    var id: Int { nutrient.rawValue }
    var fraction: Double { target > 0 ? amount / target : 0 }
    /// A limit (saturated fat, cholesterol, caffeine) gone past.
    var isOver: Bool { nutrient.isLimit && fraction > 1 }

    /// "18%", "<1%"
    var percent: String {
        fraction > 0 && fraction < 0.005 ? "<1%" : "\(Int((fraction * 100).rounded()))%"
    }
}

/// What the Nutrients card shows, and the days the Nutrients screen averages.
enum NutrientSummary {
    /// Up to `limit` nutrients worth a look: limits you've gone over first (most over first), then the
    /// vitamins and minerals furthest below their Daily Value. Nutrients none of the foods have a number for
    /// are left out, so a day of restaurant meals doesn't read as "0% of everything".
    static func highlights(_ total: Nutrition, coverage: MicronutrientCoverage, caffeineLimit: Double,
                           limit: Int = 3) -> [NutrientStatus] {
        let known = Micronutrient.allCases.filter { coverage.known($0) > 0 }
        let statuses = known.compactMap { status($0, total, caffeineLimit: caffeineLimit) }
        let over = statuses.filter(\.isOver).sorted { $0.fraction > $1.fraction }
        let low = statuses.filter { !$0.nutrient.isLimit && $0.fraction < 1 }.sorted { $0.fraction < $1.fraction }
        return Array((over + low).prefix(limit))
    }

    static func status(_ nutrient: Micronutrient, _ total: Nutrition, caffeineLimit: Double) -> NutrientStatus? {
        guard let target = nutrient == .caffeine ? caffeineLimit : nutrient.dailyValue else { return nil }
        return NutrientStatus(nutrient: nutrient, amount: total.amount(nutrient) ?? 0, target: target)
    }

    /// The average day over the days that have food logged (days with nothing logged would drag every
    /// nutrient down), and how many such days there were.
    static func dailyAverage(_ entries: [LogEntry], calendar: Calendar = .current) -> (Nutrition, days: Int) {
        let days = Set(entries.map { calendar.startOfDay(for: $0.date) }).count
        guard days > 0 else { return (.zero, 0) }
        return (entries.reduce(Nutrition.zero) { $0 + $1.nutrition }.divided(by: Double(days)), days)
    }

    /// `days` days ending on `day` (that day included).
    static func days(_ days: Int, endingOn day: Date, calendar: Calendar = .current) -> FetchDescriptor<LogEntry> {
        let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: day))!
        let start = calendar.date(byAdding: .day, value: -days, to: end)!
        return FetchDescriptor(predicate: #Predicate { $0.date >= start && $0.date < end },
                               sortBy: [SortDescriptor(\.date)])
    }
}
