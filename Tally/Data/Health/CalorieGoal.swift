import Foundation

/// Calories burned on a day, from Apple Health.
struct Burned: Hashable, Sendable {
    /// Active calories so far.
    var active: Double?
    /// Resting (basal) calories. For today this is the whole day's expected amount, not just so far
    /// (see `CalorieGoal.restingForToday`).
    var resting: Double?

    var total: Double? { resting.map { $0 + (active ?? 0) } }
}

/// The day's calorie goal: the fixed goal, the fixed goal plus exercise, or what Health says you
/// burned (maintenance), moved up or down by a set amount to gain or lose weight.
enum CalorieGoal {
    enum Mode: Hashable, Sendable {
        case fixed, plusExercise
        /// Calories burned plus `adjust`: negative to lose weight, positive to gain.
        case maintenance(adjust: Double)

        var isMaintenance: Bool { if case .maintenance = self { true } else { false } }
        var adjust: Double { if case .maintenance(let a) = self { a } else { 0 } }
    }

    /// How far a maintenance goal may move from maintenance, and in what steps.
    static let adjustRange: ClosedRange<Double> = -1000...1000
    static let adjustStep: Double = 50

    /// "Maintenance", "500 kcal under maintenance" or "250 kcal over maintenance".
    static func describe(adjust: Double) -> String {
        let n = Int(abs(adjust).rounded()).formatted()
        return adjust == 0 ? "Maintenance" : adjust < 0 ? "\(n) kcal under maintenance" : "\(n) kcal over maintenance"
    }

    /// Roughly how much weight a daily adjustment moves in a week (about 7,700 kcal per kg), or nil at
    /// maintenance. A rule of thumb, so it's shown as "about".
    static func weeklyChange(adjust: Double) -> Measurement<UnitMass>? {
        adjust == 0 ? nil : Measurement(value: abs(adjust) * 7 / 7700, unit: .kilograms)
    }

    static func mode(maintenance: Bool, addExercise: Bool, adjust: Double = 0) -> Mode {
        maintenance ? .maintenance(adjust: adjust) : addExercise ? .plusExercise : .fixed
    }

    /// Maintenance without resting calories (no Apple Watch, or a day with no data) falls back to
    /// the fixed goal, so the goal never collapses to just a few hundred active calories. The fixed
    /// goal is already the person's target, so the adjustment isn't applied to it.
    static func goal(fixed: Double, burned: Burned?, mode: Mode) -> Double {
        switch mode {
        case .fixed:
            fixed
        case .plusExercise:
            fixed + (burned?.active ?? 0)
        case .maintenance(let adjust):
            if let total = burned?.total, (burned?.resting ?? 0) > 0 { max(0, total + adjust) } else { fixed }
        }
    }

    /// Whether `goal` came from Health rather than the fixed goal.
    static func usesHealth(burned: Burned?, mode: Mode) -> Bool {
        switch mode {
        case .fixed: false
        case .plusExercise: (burned?.active ?? 0) > 0
        case .maintenance: (burned?.resting ?? 0) > 0
        }
    }

    /// Resting calories add up through the day, so 9 a.m. would show only a third of them. Today uses
    /// your usual full day instead: the average of the last week's days that have data (or what's
    /// recorded so far, if that's already more). With no history it scales up what's recorded so
    /// far once a few hours have passed, and gives nil before that.
    static func restingForToday(soFar: Double?, history: [Double], elapsed: TimeInterval,
                                dayLength: TimeInterval) -> Double? {
        let usual = history.filter { $0 > 0 }
        if !usual.isEmpty {
            return max(soFar ?? 0, usual.reduce(0, +) / Double(usual.count))
        }
        guard let soFar, soFar > 0, elapsed >= 3 * 3600, dayLength > 0 else { return nil }
        return soFar * dayLength / min(elapsed, dayLength)
    }

    /// Per-day burned calories for `days` from daily sums keyed by the start of each day.
    /// Future days get nothing; today gets its resting calories projected to the whole day.
    static func burned(days: [Date], active: [Date: Double], resting: [Date: Double], now: Date,
                       calendar: Calendar = .current) -> [Date: Burned] {
        let today = calendar.startOfDay(for: now)
        var out: [Date: Burned] = [:]
        for day in days.map(calendar.startOfDay) where day <= today {
            var b = Burned(active: active[day], resting: resting[day])
            if day == today {
                let history = (1...7).compactMap { calendar.date(byAdding: .day, value: -$0, to: today) }
                    .compactMap { resting[$0] }
                let end = calendar.date(byAdding: .day, value: 1, to: today) ?? now
                b.resting = restingForToday(soFar: resting[day], history: history,
                                            elapsed: now.timeIntervalSince(today), dayLength: end.timeIntervalSince(today))
            }
            if b.active != nil || b.resting != nil { out[day] = b }
        }
        return out
    }
}

extension Double {
    /// Whole kcal with grouping, e.g. "2,180".
    var kcalText: String { Int(rounded()).formatted() }
}
