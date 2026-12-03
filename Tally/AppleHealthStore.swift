import Foundation
import HealthKit
import Combine

/// Health data stays in memory. Each read replaces a day's snapshot, so edits,
/// deletions and permission changes in Health cannot accumulate duplicate imports.
@MainActor
final class AppleHealthStore: ObservableObject {
    @Published private(set) var isEnabled: Bool
    @Published private(set) var revision = 0
    @Published private(set) var isRequestingAccess = false
    @Published private(set) var accessError: String?

    let isAvailable: Bool
    private let store = HKHealthStore()
    private let defaults: UserDefaults
    private var observers: [HKObserverQuery] = []
    private static let enabledKey = "appleHealthReadingEnabled"

    static let nutritionTypes: [HKQuantityTypeIdentifier] = [
        .dietaryEnergyConsumed, .dietaryProtein, .dietaryCarbohydrates, .dietaryFatTotal
    ]
    static var readTypes: Set<HKObjectType> {
        Set(nutritionTypes.map { HKQuantityType($0) } + [
            HKQuantityType(.activeEnergyBurned), HKQuantityType(.appleExerciseTime)
        ]).union([HKObjectType.workoutType()])
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        isAvailable = HKHealthStore.isHealthDataAvailable()
        isEnabled = defaults.bool(forKey: Self.enabledKey)
    }

    func requestAccess() async {
        guard isAvailable, !isRequestingAccess else { return }
        isRequestingAccess = true
        accessError = nil
        defer { isRequestingAccess = false }
        do {
            // Empty sharing types is deliberate: Tally never requests write access.
            try await store.requestAuthorization(toShare: [], read: Self.readTypes)
            // This means the permission sheet completed, not that every read was allowed.
            isEnabled = true
            defaults.set(true, forKey: Self.enabledKey)
            resume()
        } catch {
            accessError = error.localizedDescription
        }
    }

    func disconnect() {
        isEnabled = false
        defaults.set(false, forKey: Self.enabledKey)
        for query in observers { store.stop(query) }
        observers.removeAll()
        refresh()
    }

    func resume() {
        guard isEnabled, isAvailable else { return }
        if observers.isEmpty {
            for case let type as HKSampleType in Self.readTypes {
                let query = HKObserverQuery(sampleType: type, predicate: nil) { [weak self] _, completion, error in
                    Task { @MainActor in
                        if error == nil { self?.refresh() }
                        completion()
                    }
                }
                observers.append(query)
                store.execute(query)
            }
        }
        refresh()
    }

    func refresh() { revision += 1 }

    func readDay(_ date: Date, calendar: Calendar) async throws -> HealthDaySnapshot {
        guard isEnabled, isAvailable else { return HealthDaySnapshot() }
        let interval = calendar.dateInterval(of: .day, for: date)!
        let predicate = HKQuery.predicateForSamples(withStart: interval.start, end: interval.end, options: .strictStartDate)
        async let nutrition = readNutrition(predicate: predicate, interval: interval)
        async let workouts = readWorkouts(predicate: predicate, interval: interval)
        async let activeCalories = sum(.activeEnergyBurned, unit: .kilocalorie(), predicate: predicate)
        async let exerciseMinutes = sum(.appleExerciseTime, unit: .minute(), predicate: predicate)
        return try await HealthDaySnapshot(nutrition: nutrition, workouts: workouts,
                                           activeCalories: activeCalories, exerciseMinutes: exerciseMinutes)
    }

    private func readNutrition(predicate: NSPredicate, interval: DateInterval) async throws -> [HealthNutritionEntry] {
        var values: [HealthMacroSample] = []
        for identifier in Self.nutritionTypes {
            let samples = try await samples(type: HKQuantityType(identifier), predicate: predicate)
            let field = HealthMacroField(identifier)
            for case let sample as HKQuantitySample in samples {
                let source = sample.sourceRevision.source
                values.append(HealthMacroSample(id: sample.uuid, sourceID: source.bundleIdentifier,
                    sourceName: source.name, start: sample.startDate, end: sample.endDate, field: field,
                    value: sample.quantity.doubleValue(for: field == .calories ? .kilocalorie() : .gram())))
            }
        }
        return HealthNutritionEntry.group(values, interval: interval,
                                           excludingSourceID: Bundle.main.bundleIdentifier)
    }

    private func readWorkouts(predicate: NSPredicate, interval: DateInterval) async throws -> [HealthWorkout] {
        let samples = try await samples(type: HKObjectType.workoutType(), predicate: predicate)
        return samples.compactMap { sample in
            guard let workout = sample as? HKWorkout,
                  workout.startDate >= interval.start, workout.startDate < interval.end else { return nil }
            return HealthWorkout(id: workout.uuid, name: Self.workoutName(workout.workoutActivityType),
                date: workout.startDate, minutes: workout.duration / 60,
                calories: workout.statistics(for: HKQuantityType(.activeEnergyBurned))?
                    .sumQuantity()?.doubleValue(for: .kilocalorie()),
                source: workout.sourceRevision.source.name)
        }.sorted { $0.date > $1.date }
    }

    private func samples(type: HKSampleType, predicate: NSPredicate) async throws -> [HKSample] {
        try await withCheckedThrowingContinuation { continuation in
            let query = HKSampleQuery(sampleType: type, predicate: predicate, limit: HKObjectQueryNoLimit,
                                      sortDescriptors: nil) { _, samples, error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume(returning: samples ?? []) }
            }
            store.execute(query)
        }
    }

    private func sum(_ identifier: HKQuantityTypeIdentifier, unit: HKUnit, predicate: NSPredicate) async throws -> Double? {
        try await withCheckedThrowingContinuation { continuation in
            let query = HKStatisticsQuery(quantityType: HKQuantityType(identifier), quantitySamplePredicate: predicate,
                                          options: .cumulativeSum) { _, statistics, error in
                if let error = error as? HKError, error.code == .errorNoData {
                    continuation.resume(returning: nil)
                } else if let error { continuation.resume(throwing: error) }
                else { continuation.resume(returning: statistics?.sumQuantity()?.doubleValue(for: unit)) }
            }
            store.execute(query)
        }
    }

    private static func workoutName(_ type: HKWorkoutActivityType) -> String {
        switch type {
        case .walking: "Walking"
        case .running: "Running"
        case .cycling: "Cycling"
        case .swimming: "Swimming"
        case .hiking: "Hiking"
        case .yoga: "Yoga"
        case .pilates: "Pilates"
        case .traditionalStrengthTraining, .functionalStrengthTraining: "Strength training"
        case .highIntensityIntervalTraining: "HIIT"
        case .elliptical: "Elliptical"
        case .rowing: "Rowing"
        case .dance, .cardioDance, .socialDance: "Dance"
        case .soccer: "Soccer"
        case .basketball: "Basketball"
        case .tennis: "Tennis"
        case .stairClimbing: "Stair climbing"
        case .mixedCardio: "Cardio"
        case .mindAndBody: "Mind & body"
        case .cooldown: "Cooldown"
        default: "Workout"
        }
    }
}

struct HealthDaySnapshot {
    var nutrition: [HealthNutritionEntry] = []
    var workouts: [HealthWorkout] = []
    var activeCalories: Double?
    var exerciseMinutes: Double?
}

struct HealthWorkout: Identifiable {
    let id: UUID
    let name: String
    let date: Date
    let minutes: Double
    let calories: Double?
    let source: String
}

enum HealthMacroField {
    case calories, protein, carbs, fat

    init(_ identifier: HKQuantityTypeIdentifier) {
        switch identifier {
        case .dietaryEnergyConsumed: self = .calories
        case .dietaryProtein: self = .protein
        case .dietaryCarbohydrates: self = .carbs
        default: self = .fat
        }
    }
}

struct HealthMacroSample {
    let id: UUID
    let sourceID: String
    let sourceName: String
    let start: Date
    let end: Date
    let field: HealthMacroField
    let value: Double
}

struct HealthMacroValues {
    var calories: Double?
    var protein: Double?
    var carbs: Double?
    var fat: Double?
}

struct HealthNutritionEntry: Identifiable {
    struct ID: Hashable {
        let sourceID: String
        let start: Date
        let end: Date
    }
    let id: ID
    let source: String
    var nutrition = HealthMacroValues()
    var date: Date { id.start }
    var calories: Double {
        nutrition.calories ?? ((nutrition.protein ?? 0) * 4 + (nutrition.carbs ?? 0) * 4 + (nutrition.fat ?? 0) * 9)
    }

    static func group(_ samples: [HealthMacroSample], interval: DateInterval,
                      excludingSourceID: String?) -> [Self] {
        var seen = Set<UUID>()
        var groups: [ID: Self] = [:]
        for sample in samples {
            guard sample.sourceID != excludingSourceID,
                  sample.start >= interval.start, sample.start < interval.end,
                  sample.value.isFinite, sample.value >= 0,
                  seen.insert(sample.id).inserted else { continue }
            // Apps may give each nutrient a slightly different timestamp. Group
            // by source and day so reported energy is never added to an estimate
            // of the same meal just because its macro timestamps differ.
            let key = ID(sourceID: sample.sourceID, start: interval.start, end: interval.end)
            var entry = groups[key] ?? Self(id: key, source: sample.sourceName)
            switch sample.field {
            case .calories: entry.nutrition.calories = (entry.nutrition.calories ?? 0) + sample.value
            case .protein: entry.nutrition.protein = (entry.nutrition.protein ?? 0) + sample.value
            case .carbs: entry.nutrition.carbs = (entry.nutrition.carbs ?? 0) + sample.value
            case .fat: entry.nutrition.fat = (entry.nutrition.fat ?? 0) + sample.value
            }
            groups[key] = entry
        }
        return groups.values.sorted {
            if $0.date != $1.date { return $0.date > $1.date }
            return $0.id.sourceID < $1.id.sourceID
        }
    }
}
