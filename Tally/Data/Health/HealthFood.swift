import Foundation
import HealthKit

/// How a logged food becomes Apple Health samples, and which samples a sync adds or removes.
///
/// Each entry is saved as one dietary sample per nutrient (energy, protein, carbs, fat, and fiber,
/// sugar and sodium when known), all stamped with the entry's ID and a version string built from its
/// numbers. A sync compares what Tally has with what it saved before: unchanged entries are left
/// alone, changed ones are removed and saved again, and samples whose entry is gone are removed.
enum HealthFood {
    static let entryKey = "TallyEntryID"
    static let versionKey = "TallyEntryVersion"
    /// How far back a sync looks. Edits to older days don't reach Health.
    static let windowDays = 30

    /// The nutrient types Tally writes.
    static let types: [HKQuantityTypeIdentifier] = [
        .dietaryEnergyConsumed, .dietaryProtein, .dietaryCarbohydrates, .dietaryFatTotal,
        .dietaryFiber, .dietarySugar, .dietarySodium,
    ]

    /// What a sync needs from a `LogEntry`, copied out so it can cross to HealthKit.
    struct Entry: Hashable, Sendable {
        let id: UUID
        let date: Date
        let name: String
        let nutrition: Nutrition

        init(id: UUID, date: Date, name: String, nutrition: Nutrition) {
            self.id = id; self.date = date; self.name = name; self.nutrition = nutrition
        }

        @MainActor init(_ e: LogEntry) {
            self.init(id: e.id, date: e.date, name: e.name, nutrition: e.nutrition)
        }
    }

    struct Quantity: Equatable {
        let type: HKQuantityTypeIdentifier
        let value: Double
        let unit: HKUnit
    }

    /// The samples for an entry. Energy and the three macros are always written (0 included), so the
    /// day's totals in Health match Tally's; fiber, sugar and sodium only when the food has them.
    static func quantities(_ e: Entry) -> [Quantity] {
        let n = e.nutrition
        let g = HKUnit.gram()
        let all: [(HKQuantityTypeIdentifier, Double?, HKUnit)] = [
            (.dietaryEnergyConsumed, n.kcal, .kilocalorie()),
            (.dietaryProtein, n.protein, g),
            (.dietaryCarbohydrates, n.carbs, g),
            (.dietaryFatTotal, n.fat, g),
            (.dietaryFiber, n.fiber, g),
            (.dietarySugar, n.sugar, g),
            (.dietarySodium, n.sodium, .gramUnit(with: .milli)),
        ]
        return all.compactMap { type, value, unit in
            guard let value, value.isFinite else { return nil }
            return Quantity(type: type, value: max(0, value), unit: unit)
        }
    }

    /// Changes whenever anything Tally writes for the entry changes.
    static func version(_ e: Entry) -> String {
        let n = e.nutrition
        func f(_ v: Double?) -> String { v.map { String(format: "%.2f", $0) } ?? "-" }
        return [String(Int(e.date.timeIntervalSince1970.rounded())), f(n.kcal), f(n.protein), f(n.carbs),
                f(n.fat), f(n.fiber), f(n.sugar), f(n.sodium), e.name].joined(separator: "|")
    }

    @MainActor static func samples(_ e: Entry) -> [HKQuantitySample] {
        let metadata: [String: Any] = [
            HKMetadataKeyFoodType: e.name,
            entryKey: e.id.uuidString,
            versionKey: version(e),
        ]
        return quantities(e).map {
            HKQuantitySample(type: HKQuantityType($0.type), quantity: HKQuantity(unit: $0.unit, doubleValue: $0.value),
                             start: e.date, end: e.date, metadata: metadata)
        }
    }

    /// A sample Tally saved before, as far as a sync cares.
    struct Saved<S> {
        let entryID: String?
        let version: String?
        let sample: S
    }

    /// Which entries to (re)write and which saved samples to remove.
    static func plan<S>(want: [Entry], have: [Saved<S>]) -> (write: [Entry], delete: [S]) {
        var wanted: [String: Entry] = [:]
        for e in want { wanted[e.id.uuidString] = e }
        let groups = Dictionary(grouping: have, by: \.entryID)
        var keep = Set<String>()
        var delete: [S] = []
        for (id, saved) in groups {
            if let id, let e = wanted[id] {
                let v = version(e)
                if saved.count == quantities(e).count, saved.allSatisfy({ $0.version == v }) {
                    keep.insert(id)
                    continue
                }
            }
            delete += saved.map(\.sample)
        }
        var seen = Set<String>()
        let write = want.filter { !keep.contains($0.id.uuidString) && seen.insert($0.id.uuidString).inserted }
        return (write, delete)
    }

    /// The first day a sync covers.
    static func windowStart(now: Date = .now, calendar: Calendar = .current) -> Date {
        let today = calendar.startOfDay(for: now)
        return calendar.date(byAdding: .day, value: -windowDays, to: today) ?? today
    }

    /// The end of today: entries logged for later days are sent once their day comes.
    static func windowEnd(now: Date = .now, calendar: Calendar = .current) -> Date {
        let today = calendar.startOfDay(for: now)
        return calendar.date(byAdding: .day, value: 1, to: today) ?? now
    }
}
