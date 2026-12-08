import Foundation

/// A Codable value in `@AppStorage`: JSON, or "" for none.
struct Stored<Value: Codable & Hashable>: RawRepresentable, Hashable {
    var value: Value?

    init(_ value: Value? = nil) { self.value = value }

    init(rawValue: String) {
        value = rawValue.data(using: .utf8).flatMap { try? JSONDecoder().decode(Value.self, from: $0) }
    }

    var rawValue: String {
        guard let value, let data = try? JSONEncoder().encode(value) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }
}

/// What the starting estimate of expenditure needs: sex, age and height (Mifflin-St Jeor), and for
/// people without a body fat reading, an estimate of it (Deurenberg). Read from Apple Health or typed.
struct BodyProfile: Codable, Hashable, Sendable {
    enum Sex: String, Codable, CaseIterable, Sendable { case male, female }

    var sex: Sex?
    var birthYear: Int?
    var heightCm: Double?

    static let key = "plan.profile"

    var isComplete: Bool { sex != nil && birthYear != nil && (heightCm ?? 0) > 0 }

    func age(now: Date = .now, calendar: Calendar = .current) -> Int? {
        birthYear.map { calendar.component(.year, from: now) - $0 }
    }
}

/// The Plan tab's goal: a body fat % or a weight, a pace, and whether the weekly check-in sets the
/// calorie and macro goals. Stored as JSON in UserDefaults.
struct BodyPlan: Codable, Hashable, Sendable {
    enum Target: String, Codable, CaseIterable, Sendable {
        case bodyFat, weight
    }

    /// Where the starting estimate of expenditure comes from, before there's enough data to learn it.
    /// (`health` is from an earlier version and is read as `estimate`.)
    enum MaintenanceSource: String, Codable, CaseIterable, Sendable {
        case health, estimate, custom
    }

    enum Activity: String, Codable, CaseIterable, Sendable {
        case sedentary, light, moderate, active

        /// Physical activity level: total expenditure ÷ resting (FAO/WHO/UNU).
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
    /// Whether check-ins set the calorie and macro goals.
    var setsGoals = true
    var started = Date.now
    /// Trend weight when the plan was made, for the progress bar.
    var startWeightKg: Double?
    /// Carbs' share of the calories left after protein, from the goals when the plan was saved.
    var carbShare: Double?
    /// Weekly check-ins, oldest first (the last 26 are kept).
    var checkIns: [CheckIn]?

    static let paces: [Double] = [0.25, 0.5, 0.75, 1.0]
    static let proteinRange: ClosedRange<Double> = 1.6...3.0
    /// The plan never sets a calorie goal under this.
    static let minimumKcal = 1200.0
    /// Fat is kept at least this share of calories (the low end of the IOM's acceptable range).
    static let minimumFatShare = 0.20
    static let key = "plan.body"

    var lastCheckIn: CheckIn? { checkIns?.last }

    /// Uses a typed maintenance as the starting estimate, or the formula's.
    var usesCustomStart: Bool { maintenanceSource == .custom }
}

/// A weekly check-in: what the algorithm estimated and the targets it set for the week.
struct CheckIn: Codable, Hashable, Sendable {
    var date: Date
    var expenditure: Double
    var plusMinus: Double
    var trendKg: Double
    var kcal: Double
    var protein: Double
    var carbs: Double
    var fat: Double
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
    /// Body fat from recent scale readings, or nil.
    var bodyFat: Double?
    var bodyFatDate: Date?
    /// Body fat estimated from BMI, age and sex when there's no reading (Deurenberg).
    var estimatedBodyFat: Double?
    /// Trend weight change over the last 30 days, or nil with less than two weeks of weigh-ins.
    var change30: Double?

    /// The scale's body fat, or the estimate.
    var bodyFatForMath: Double? { bodyFat ?? estimatedBodyFat }
    var leanKg: Double? { bodyFatForMath.map { weightKg * (1 - $0) } }
    var fatKg: Double? { bodyFatForMath.map { weightKg * $0 } }
    var isBodyFatMeasured: Bool { bodyFat != nil }
}

/// What following the plan looks like from where you are.
struct PlanOutlook: Hashable, Sendable {
    enum Direction: Hashable, Sendable { case lose, gain, maintain }

    /// nil for a body fat goal without body fat (measured or estimated).
    var goalWeightKg: Double?
    /// The body fat you'd be at the goal weight, keeping today's lean mass.
    var goalBodyFat: Double?
    var direction: Direction
    /// kg a week, signed, at the plan's pace from today's weight.
    var weeklyKg: Double
    /// kcal stored or released per kg of weight change for this body (see `BodyMath.energyDensity`).
    var energyDensity: Double
    /// kcal a day under (negative) or over expenditure for the pace.
    var dailyAdjust: Double
    var toGoKg: Double
    var weeks: Double?
    var goalDate: Date?
    /// 0...1 from the plan's start weight to the goal.
    var progress: Double?
}

/// The goals a check-in sets, written to the same settings Goals edits.
struct PlanGoals: Hashable, Sendable {
    var kcal: Double
    var protein: Double
    var carbs: Double
    var fat: Double
}

extension PlanGoals {
    init(_ checkIn: CheckIn) {
        self.init(kcal: checkIn.kcal, protein: checkIn.protein, carbs: checkIn.carbs, fat: checkIn.fat)
    }

    /// Writes the goals where Today and Goals read them, as a fixed goal (the plan's expenditure
    /// already counts exercise). Returns whether anything changed.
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
        set(false, AppleHealth.Keys.maintenance)
        set(false, AppleHealth.Keys.addExercise)
        return changed
    }
}
