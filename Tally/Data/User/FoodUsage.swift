import Foundation
import SwiftData

/// How often and how recently you've logged each food, read from the diary when Add Food opens.
/// Nothing is stored separately, so editing or deleting an entry is reflected the next time.
struct FoodUsage: Sendable {
    /// Entries older than this don't count.
    static let window: TimeInterval = 180 * 86_400
    /// A use counts half as much after this long.
    static let halfLife: TimeInterval = 30 * 86_400

    /// One diary entry, as far as usage cares.
    struct Use: Sendable {
        let sourceID: String
        let date: Date
        let meal: Meal
        let name: String
        let brand: String?
        let quantity: Double
        let unitLabel: String
        let amountDescription: String
        let kcal: Double
        /// The food's icon key (see `FoodIcons`).
        var icon: String = FoodIcons.food
    }

    struct Stat: Sendable {
        /// Sum of 0.5^(age / half-life) over the food's uses.
        var weight = 0.0
        var mealWeight: [Meal: Double] = [:]
        var count = 0
        /// The newest use: its name, amount and meal.
        var last: Use
    }

    private(set) var stats: [String: Stat] = [:]

    init(_ uses: [Use], now: Date = .now) {
        for use in uses {
            let age = max(0, now.timeIntervalSince(use.date))
            guard age <= Self.window else { continue }
            let w = pow(0.5, age / Self.halfLife)
            var stat = stats[use.sourceID] ?? Stat(last: use)
            stat.weight += w
            stat.mealWeight[use.meal, default: 0] += w
            stat.count += 1
            if use.date > stat.last.date { stat.last = use }
            stats[use.sourceID] = stat
        }
    }

    @MainActor
    static func load(_ context: ModelContext, now: Date = .now) -> FoodUsage {
        let start = now.addingTimeInterval(-window)
        let entries = (try? context.fetch(FetchDescriptor<LogEntry>(predicate: #Predicate { $0.date >= start }))) ?? []
        return FoodUsage(entries.compactMap(\.use), now: now)
    }

    /// 0 for a food you haven't logged, rising toward 1 for one you log often and recently
    /// (once today ≈ 0.63, three times this week ≈ 0.9, once three months ago ≈ 0.12).
    func score(_ sourceID: String) -> Double {
        1 - exp(-(stats[sourceID]?.weight ?? 0))
    }

    /// What you logged last time, to pre-fill the amount.
    func last(_ sourceID: String) -> Use? { stats[sourceID]?.last }

    /// Foods you usually have at this meal, most used first.
    func recents(for meal: Meal, excluding: Set<String> = [], limit: Int = 10) -> [Use] {
        stats.values
            .filter { !excluding.contains($0.last.sourceID) }
            .compactMap { s in s.mealWeight[meal].map { (s.last, $0) } }
            .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.date > $1.0.date }
            .prefix(limit).map(\.0)
    }

    /// Everything else you've logged lately, newest first.
    func recents(excluding: Set<String>, limit: Int = 10) -> [Use] {
        stats.values.map(\.last)
            .filter { !excluding.contains($0.sourceID) }
            .sorted { $0.date > $1.date }
            .prefix(limit).map { $0 }
    }
}

extension FoodUsage {
    /// One row per food as you'd name it: the same product under two barcodes (two package sizes of one milk)
    /// shows once, as its first (best-ranked) use.
    static func distinctByName(_ uses: [Use]) -> [Use] {
        var seen = Set<String>()
        return uses.filter { use in
            let key = [use.name, use.brand ?? ""].map { $0.lowercased().trimmingCharacters(in: .whitespaces) }
            return seen.insert(key.joined(separator: "|")).inserted
        }
    }
}

extension LogEntry {
    var use: FoodUsage.Use? {
        foodSourceID.map {
            FoodUsage.Use(sourceID: $0, date: date, meal: meal, name: name, brand: brand, quantity: quantity,
                          unitLabel: unitLabel, amountDescription: amountDescription, kcal: nutrition.kcal, icon: icon)
        }
    }
}
