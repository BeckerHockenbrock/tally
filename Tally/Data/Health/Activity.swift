import Foundation
import HealthKit

/// One day of what Apple Health recorded: calories burned and steps.
/// Today's values are what's recorded so far.
struct ActivityDay: Hashable, Sendable {
    let date: Date
    var resting: Double?
    var active: Double?
    var steps: Double?

    /// Resting plus active. Needs resting, since a day without it (the watch off) would look tiny.
    var total: Double? { resting.map { $0 + (active ?? 0) } }
}

/// A workout from Apple Health.
struct WorkoutRecord: Hashable, Sendable, Identifiable {
    let id: UUID
    let start: Date
    let duration: TimeInterval
    /// Active calories during the workout, where the app that recorded it saved them.
    let kcal: Double?
    let kind: Kind

    struct Kind: Hashable, Sendable {
        let name: String
        let symbol: String
    }
}

/// Apple Health's numbers for the Expenditure tab, from `ActivityDay`s.
enum ActivitySummary {
    /// Days on the chart and in Health's average.
    static let windowDays = 30
    /// Health's average needs this many days with resting calories to be shown.
    static let minDays = 14

    /// The last `windowDays` days through yesterday.
    static func window(now: Date, calendar: Calendar = .current) -> Range<Date> {
        let today = calendar.startOfDay(for: now)
        return (calendar.date(byAdding: .day, value: -windowDays, to: today) ?? today)..<today
    }

    /// Average calories burned a day in `range`, over days with resting calories (see `ActivityDay.total`).
    /// Nil until there are `minDays` of them.
    static func averageBurn(_ days: [ActivityDay], in range: Range<Date>) -> Double? {
        let totals = days.filter { range.contains($0.date) }.compactMap(\.total)
        guard totals.count >= minDays else { return nil }
        return totals.reduce(0, +) / Double(totals.count)
    }

    /// How Apple Health's average burn compares to what food and weigh-ins show.
    enum Comparison: Equatable {
        /// Within 3%.
        case matches
        /// Health is higher or lower by this fraction (0.07 is 7%).
        case higher(Double), lower(Double)
    }

    static func compare(health: Double, learned: Double) -> Comparison {
        guard learned > 0 else { return .matches }
        let diff = (health - learned) / learned
        if abs(diff) < 0.03 { return .matches }
        return diff > 0 ? .higher(diff) : .lower(-diff)
    }

    /// Average active calories on each weekday in `range`, starting with the calendar's first weekday.
    /// A weekday with no active calories recorded is nil.
    static func weekdayActive(_ days: [ActivityDay], in range: Range<Date>,
                              calendar: Calendar = .current) -> [(weekday: Int, average: Double?)] {
        var sums: [Int: (Double, Int)] = [:]
        for d in days where range.contains(d.date) {
            guard let active = d.active else { continue }
            let w = calendar.component(.weekday, from: d.date)
            let s = sums[w] ?? (0, 0)
            sums[w] = (s.0 + active, s.1 + 1)
        }
        return (0..<7).map { i in
            let w = (calendar.firstWeekday - 1 + i) % 7 + 1
            return (w, sums[w].map { $0.0 / Double($0.1) })
        }
    }

    /// Average steps a day in `range`, over days with steps recorded.
    static func averageSteps(_ days: [ActivityDay], in range: Range<Date>) -> Double? {
        let steps = days.filter { range.contains($0.date) }.compactMap(\.steps).filter { $0 > 0 }
        return steps.isEmpty ? nil : steps.reduce(0, +) / Double(steps.count)
    }

    /// Workouts grouped by kind, most time first. Past `limit` kinds, the rest are one "Other" slice.
    struct WorkoutSlice: Hashable, Identifiable {
        let name: String
        let symbol: String
        var count: Int
        var duration: TimeInterval
        var kcal: Double
        var id: String { name }
    }

    static func workoutMix(_ workouts: [WorkoutRecord], limit: Int = 4) -> [WorkoutSlice] {
        var byName: [String: WorkoutSlice] = [:]
        for w in workouts {
            var s = byName[w.kind.name] ?? WorkoutSlice(name: w.kind.name, symbol: w.kind.symbol, count: 0, duration: 0, kcal: 0)
            s.count += 1
            s.duration += w.duration
            s.kcal += w.kcal ?? 0
            byName[w.kind.name] = s
        }
        let sorted = byName.values.sorted { ($0.duration, $1.name) > ($1.duration, $0.name) }
        guard sorted.count > limit else { return sorted }
        let rest = sorted.dropFirst(limit - 1)
        let other = WorkoutSlice(name: "Other", symbol: "ellipsis", count: rest.map(\.count).reduce(0, +),
                                 duration: rest.map(\.duration).reduce(0, +), kcal: rest.map(\.kcal).reduce(0, +))
        return Array(sorted.prefix(limit - 1)) + [other]
    }

    /// "45 min" or "1 h 20 min".
    static func durationText(_ seconds: TimeInterval) -> String {
        let minutes = Int((seconds / 60).rounded())
        if minutes < 60 { return "\(minutes) min" }
        let rest = minutes % 60
        return rest == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(rest) min"
    }
}

extension WorkoutRecord.Kind {
    /// A name and SF Symbol for a workout type, with a general one for the rest.
    init(_ type: HKWorkoutActivityType) {
        switch type {
        case .running: self.init(name: "Run", symbol: "figure.run")
        case .walking: self.init(name: "Walk", symbol: "figure.walk")
        case .hiking: self.init(name: "Hike", symbol: "figure.hiking")
        case .cycling: self.init(name: "Cycling", symbol: "figure.outdoor.cycle")
        case .swimming: self.init(name: "Swim", symbol: "figure.pool.swim")
        case .traditionalStrengthTraining: self.init(name: "Strength training", symbol: "dumbbell.fill")
        case .functionalStrengthTraining: self.init(name: "Functional strength", symbol: "figure.strengthtraining.functional")
        case .highIntensityIntervalTraining: self.init(name: "HIIT", symbol: "figure.highintensity.intervaltraining")
        case .coreTraining: self.init(name: "Core training", symbol: "figure.core.training")
        case .crossTraining: self.init(name: "Cross training", symbol: "figure.cross.training")
        case .mixedCardio: self.init(name: "Cardio", symbol: "figure.mixed.cardio")
        case .elliptical: self.init(name: "Elliptical", symbol: "figure.elliptical")
        case .rowing: self.init(name: "Rowing", symbol: "figure.rower")
        case .stairClimbing, .stairs, .stepTraining: self.init(name: "Stairs", symbol: "figure.stair.stepper")
        case .yoga: self.init(name: "Yoga", symbol: "figure.yoga")
        case .pilates: self.init(name: "Pilates", symbol: "figure.pilates")
        case .flexibility: self.init(name: "Flexibility", symbol: "figure.flexibility")
        case .cooldown: self.init(name: "Cooldown", symbol: "figure.cooldown")
        case .socialDance, .cardioDance: self.init(name: "Dance", symbol: "figure.dance")
        case .boxing, .kickboxing: self.init(name: "Boxing", symbol: "figure.boxing")
        case .soccer: self.init(name: "Soccer", symbol: "figure.soccer")
        case .basketball: self.init(name: "Basketball", symbol: "figure.basketball")
        case .tennis: self.init(name: "Tennis", symbol: "figure.tennis")
        case .pickleball: self.init(name: "Pickleball", symbol: "figure.pickleball")
        case .golf: self.init(name: "Golf", symbol: "figure.golf")
        case .climbing: self.init(name: "Climbing", symbol: "figure.climbing")
        case .snowSports, .downhillSkiing, .crossCountrySkiing, .snowboarding:
            self.init(name: "Snow sports", symbol: "figure.skiing.downhill")
        default: self.init(name: "Workout", symbol: "figure.mixed.cardio")
        }
    }
}
