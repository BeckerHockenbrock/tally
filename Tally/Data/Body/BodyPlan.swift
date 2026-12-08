import Foundation

/// The Plan tab's goal: a body fat % or a weight to reach, at a pace, and whether it sets the daily
/// calorie and protein goals. Stored as JSON in UserDefaults (see `Stored`).
struct BodyPlan: Codable, Hashable, Sendable {
    enum Target: String, Codable, CaseIterable, Sendable {
        case bodyFat, weight
    }

    /// Where maintenance (the calories that keep weight steady) comes from.
    enum MaintenanceSource: String, Codable, CaseIterable, Sendable {
        /// What Apple Health says was burned each day (needs an Apple Watch for resting calories).
        case health
        /// From lean mass and how active you are.
        case estimate
        /// A number the person typed.
        case custom
    }

    enum Activity: String, Codable, CaseIterable, Sendable {
        case sedentary, light, moderate, active

        /// Multiplies resting calories (Katch-McArdle) into a day's total.
        var factor: Double {
            switch self {
            case .sedentary: 1.2
            case .light: 1.375
            case .moderate: 1.55
            case .active: 1.725
            }
        }

        var title: String {
            switch self {
            case .sedentary: "Mostly sitting"
            case .light: "Lightly active"
            case .moderate: "Active"
            case .active: "Very active"
            }
        }

        var detail: String {
            switch self {
            case .sedentary: "Desk job, little exercise"
            case .light: "Walks, exercise 1–3 days a week"
            case .moderate: "Exercise 3–5 days a week"
            case .active: "Hard training 6–7 days a week"
            }
        }
    }

    var target = Target.bodyFat
    var goalWeightKg: Double?
    /// A fraction: 0.15 for 15%.
    var goalBodyFat: Double?
    /// Percent of body weight per week (0.5 = 0.5%).
    var pace = 0.5
    var maintenanceSource = MaintenanceSource.estimate
    var activity = Activity.light
    var customMaintenance = 2500.0
    var proteinPerKgLean = 2.2
    /// Whether the plan sets the calorie and protein goals.
    var setsGoals = true
    var started = Date.now
    /// Trend weight when the plan was made, for the progress bar.
    var startWeightKg: Double?
    /// Carbs' share of the calories left after protein (fat gets the rest), from the goals when the plan
    /// was saved. Kept here so re-rounding the grams doesn't drift the split each time the plan updates.
    var carbShare: Double?

    static let paces: [Double] = [0.25, 0.5, 0.75, 1.0]
    static let proteinRange: ClosedRange<Double> = 1.6...3.0
    /// The plan never sets a calorie goal under this.
    static let minimumKcal = 1200.0

    static let key = "plan.body"

    /// The plan in `@AppStorage`: JSON, or "" for no plan.
    struct Stored: RawRepresentable, Hashable {
        var plan: BodyPlan?

        init(_ plan: BodyPlan? = nil) { self.plan = plan }

        init(rawValue: String) {
            plan = rawValue.data(using: .utf8).flatMap { try? JSONDecoder().decode(BodyPlan.self, from: $0) }
        }

        var rawValue: String {
            guard let plan, let data = try? JSONEncoder().encode(plan) else { return "" }
            return String(decoding: data, as: UTF8.self)
        }
    }
}

/// A value on a day, such as the day's average weight.
struct DayValue: Hashable, Sendable {
    var date: Date
    var value: Double
}

/// Where your body is now, from the weigh-ins.
struct BodyStatus: Hashable, Sendable {
    /// Each day's average weight.
    var days: [DayValue]
    /// The smoothed weight on each weigh-in day (see `BodyMath.trend`).
    var trend: [DayValue]
    /// Today's trend weight: what the plan works from.
    var weightKg: Double
    /// The newest weigh-in with a weight.
    var latestKg: Double
    var latestDate: Date
    /// Body fat from recent readings, or nil when there are none in the last `BodyMath.bodyFatMaxAge` days.
    var bodyFat: Double?
    var bodyFatDate: Date?
    /// Trend weight change over the last 30 days, or nil with less than two weeks of weigh-ins.
    var change30: Double?

    var leanKg: Double? { bodyFat.map { weightKg * (1 - $0) } }
    var fatKg: Double? { bodyFat.map { weightKg * $0 } }
}

/// What following the plan looks like from where you are.
struct PlanOutlook: Hashable, Sendable {
    enum Direction: Hashable, Sendable { case lose, gain, maintain }

    /// nil for a body fat goal with no body fat reading yet.
    var goalWeightKg: Double?
    /// The body fat you'd be at the goal weight, keeping today's lean mass; nil without a reading.
    var goalBodyFat: Double?
    var direction: Direction
    /// kcal a day under (negative) or over (positive) maintenance.
    var dailyAdjust: Double
    /// kg a week, signed, from `dailyAdjust`.
    var weeklyKg: Double
    var toGoKg: Double
    var weeks: Double?
    var goalDate: Date?
    /// 0...1 from the plan's start weight to the goal.
    var progress: Double?
    /// Estimated maintenance (also the fallback when Health's is missing).
    var maintenance: Double
    var protein: Double
    /// Protein from lean mass, or from body weight when there's no body fat reading.
    var proteinFromLean: Bool
}

/// The goals the plan sets, written to the same settings Goals edits.
struct PlanGoals: Hashable, Sendable {
    /// Each day's goal follows Health's calories burned plus `adjust`.
    var useHealth: Bool
    var adjust: Double
    /// The fixed goal (the fallback when `useHealth`).
    var kcal: Double
    var protein: Double
    var carbs: Double
    var fat: Double
}

enum BodyMath {
    /// How much of a day's gap between the scale and the trend the trend closes (Hacker's Diet uses 0.1).
    static let smoothing = 0.1
    static let kcalPerKg = 7700.0
    /// Body fat readings older than this are left out.
    static let bodyFatMaxAge = 90
    /// Within this of the goal counts as there.
    static let atGoalKg = 0.5

    /// Average weight per day, oldest first.
    static func days(_ readings: [BodyReading], calendar: Calendar = .current) -> [DayValue] {
        var sums: [Date: (Double, Int)] = [:]
        for r in readings {
            guard let kg = r.weightKg, kg > 0 else { continue }
            let day = calendar.startOfDay(for: r.date)
            let s = sums[day] ?? (0, 0)
            sums[day] = (s.0 + kg, s.1 + 1)
        }
        return sums.map { DayValue(date: $0.key, value: $0.value.0 / Double($0.value.1)) }.sorted { $0.date < $1.date }
    }

    /// Smoothed weight, so a salty dinner or a glass of water doesn't move the plan. Each day the trend
    /// moves `smoothing` of the way to the scale; a gap of n days counts as n days of moving.
    static func trend(_ days: [DayValue], calendar: Calendar = .current) -> [DayValue] {
        guard let first = days.first else { return [] }
        var out = [first]
        var value = first.value
        var last = first.date
        for d in days.dropFirst() {
            let gap = Double(max(1, calendar.dateComponents([.day], from: last, to: d.date).day ?? 1))
            value += (1 - pow(1 - smoothing, gap)) * (d.value - value)
            out.append(DayValue(date: d.date, value: value))
            last = d.date
        }
        return out
    }

    /// Body fat: the average of the readings in the two weeks up to the newest one (scales are noisy),
    /// when the newest is no older than `bodyFatMaxAge` days.
    static func bodyFat(_ readings: [BodyReading], now: Date, calendar: Calendar = .current) -> (value: Double, date: Date)? {
        let withFat = readings.filter { ($0.bodyFat ?? 0) > 0 }.sorted { $0.date < $1.date }
        guard let newest = withFat.last,
              let cutoff = calendar.date(byAdding: .day, value: -bodyFatMaxAge, to: now), newest.date >= cutoff,
              let from = calendar.date(byAdding: .day, value: -14, to: newest.date)
        else { return nil }
        let recent = withFat.filter { $0.date >= from }.compactMap(\.bodyFat)
        return (recent.reduce(0, +) / Double(recent.count), newest.date)
    }

    static func status(_ readings: [BodyReading], now: Date = .now, calendar: Calendar = .current) -> BodyStatus? {
        let days = days(readings, calendar: calendar)
        let trend = trend(days, calendar: calendar)
        guard let current = trend.last,
              let latest = readings.filter({ ($0.weightKg ?? 0) > 0 }).max(by: { $0.date < $1.date }),
              let latestKg = latest.weightKg
        else { return nil }
        let fat = bodyFat(readings, now: now, calendar: calendar)
        var change: Double?
        if let first = trend.first, let monthAgo = calendar.date(byAdding: .day, value: -30, to: current.date),
           calendar.dateComponents([.day], from: first.date, to: current.date).day ?? 0 >= 14 {
            let then = trend.last { $0.date <= monthAgo } ?? first
            change = current.value - then.value
        }
        return BodyStatus(days: days, trend: trend, weightKg: current.value, latestKg: latestKg, latestDate: latest.date,
                          bodyFat: fat?.value, bodyFatDate: fat?.date, change30: change)
    }

    /// Carbs' share of the calories in `carbs` and `fat`.
    static func carbShare(carbs: Double, fat: Double) -> Double {
        let carbKcal = carbs * 4, fatKcal = fat * 9
        return carbKcal + fatKcal > 0 ? carbKcal / (carbKcal + fatKcal) : 0.5
    }

    /// Resting calories from lean mass (Katch-McArdle) times activity. Without body fat, lean mass is
    /// taken as 75% of weight.
    static func maintenance(status: BodyStatus, activity: BodyPlan.Activity) -> Double {
        let lean = status.leanKg ?? status.weightKg * 0.75
        return ((370 + 21.6 * lean) * activity.factor / 10).rounded() * 10
    }

    static func outlook(_ plan: BodyPlan, status: BodyStatus, now: Date = .now, calendar: Calendar = .current) -> PlanOutlook {
        let current = status.weightKg
        let lean = status.leanKg
        let goalWeight: Double? = switch plan.target {
        case .weight: plan.goalWeightKg
        case .bodyFat: both(lean, plan.goalBodyFat).map { lean, fat in lean / (1 - min(0.6, fat)) }
        }
        let goalFat: Double? = switch plan.target {
        case .bodyFat: plan.goalBodyFat
        case .weight: both(lean, goalWeight).flatMap { lean, goal in goal > 0 ? max(0, (goal - lean) / goal) : nil }
        }

        let gap = (goalWeight ?? current) - current
        let direction: PlanOutlook.Direction = abs(gap) < atGoalKg ? .maintain : gap < 0 ? .lose : .gain
        var adjust = 0.0
        if direction != .maintain {
            let weekly = current * plan.pace / 100
            let raw = weekly * kcalPerKg / 7 * (direction == .lose ? -1 : 1)
            adjust = min(CalorieGoal.adjustRange.upperBound, max(CalorieGoal.adjustRange.lowerBound,
                         (raw / CalorieGoal.adjustStep).rounded() * CalorieGoal.adjustStep))
        }
        let weeklyKg = adjust * 7 / kcalPerKg
        let toGo = direction == .maintain ? 0 : abs(gap)
        let weeks = weeklyKg != 0 ? toGo / abs(weeklyKg) : direction == .maintain && goalWeight != nil ? 0 : nil
        let goalDate = weeks.flatMap { calendar.date(byAdding: .day, value: Int(($0 * 7).rounded()), to: now) }

        var progress: Double?
        if let start = plan.startWeightKg, let goalWeight {
            let total = goalWeight - start
            progress = abs(total) < 0.01 ? 1 : min(1, max(0, (current - start) / total))
        }

        let protein = lean.map { $0 * plan.proteinPerKgLean } ?? current * plan.proteinPerKgLean * 0.8
        return PlanOutlook(goalWeightKg: goalWeight, goalBodyFat: goalFat, direction: direction, dailyAdjust: adjust,
                           weeklyKg: weeklyKg, toGoKg: toGo, weeks: weeks, goalDate: goalDate, progress: progress,
                           maintenance: maintenance(status: status, activity: plan.activity),
                           protein: (protein / 5).rounded() * 5, proteinFromLean: lean != nil)
    }

    /// The goals to set. Protein comes from the plan; the calories left go to carbs and fat in the plan's
    /// split (or the current goals' split), so a carb-heavy or fat-heavy setup stays that way.
    static func goals(_ plan: BodyPlan, outlook: PlanOutlook, healthConnected: Bool,
                      carbs: Double, fat: Double) -> PlanGoals {
        let useHealth = plan.maintenanceSource == .health && healthConnected
        let base = plan.maintenanceSource == .custom ? plan.customMaintenance : outlook.maintenance
        let kcal = max(BodyPlan.minimumKcal, ((base + outlook.dailyAdjust) / 10).rounded() * 10)
        let rest = max(0, kcal - outlook.protein * 4)
        let carbShare = plan.carbShare ?? BodyMath.carbShare(carbs: carbs, fat: fat)
        func five(_ g: Double) -> Double { (g / 5).rounded() * 5 }
        return PlanGoals(useHealth: useHealth, adjust: useHealth ? outlook.dailyAdjust : 0, kcal: kcal,
                         protein: outlook.protein, carbs: five(rest * carbShare / 4), fat: five(rest * (1 - carbShare) / 9))
    }
}

private func both<A, B>(_ a: A?, _ b: B?) -> (A, B)? {
    guard let a, let b else { return nil }
    return (a, b)
}

extension PlanGoals {
    /// Writes the goals where Today and Goals read them. Returns whether anything changed.
    @discardableResult
    func apply(to defaults: UserDefaults = .standard) -> Bool {
        var changed = false
        func set(_ value: Double, _ key: String) {
            if defaults.object(forKey: key) as? Double != value { defaults.set(value, forKey: key); changed = true }
        }
        func set(_ value: Bool, _ key: String) {
            if defaults.object(forKey: key) as? Bool != value { defaults.set(value, forKey: key); changed = true }
        }
        set(kcal, Goals.kcalKey)
        set(protein, Goals.proteinKey)
        set(carbs, Goals.carbsKey)
        set(fat, Goals.fatKey)
        set(useHealth, AppleHealth.Keys.maintenance)
        if useHealth { set(adjust, AppleHealth.Keys.maintenanceAdjust) }
        // An activity-based or typed maintenance already counts exercise.
        set(false, AppleHealth.Keys.addExercise)
        return changed
    }
}
