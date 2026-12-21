import Foundation
import HealthKit

/// Steps and workouts, read for the Expenditure tab next to calories burned.
extension AppleHealth {
    static let activityTypes: [HKObjectType] = [HKQuantityType(.stepCount), HKObjectType.workoutType()]

    /// Connected before steps and workouts were read: Health still has to ask about them.
    func needsActivityAccess() async -> Bool {
        guard isConnected, isAvailable else { return false }
        let status = try? await store.statusForAuthorizationRequest(toShare: [], read: Set(Self.activityTypes))
        return status == .shouldRequest
    }

    /// The last `count` days up to today, oldest first. Today's values are so far.
    func activityDays(count: Int, now: Date = .now, calendar: Calendar = .current) async -> [ActivityDay] {
        let today = calendar.startOfDay(for: now)
        guard isConnected, isAvailable,
              let start = calendar.date(byAdding: .day, value: -(count - 1), to: today),
              let end = calendar.date(byAdding: .day, value: 1, to: today)
        else { return [] }
        async let resting = dailySums(Self.restingEnergy, from: start, to: end, calendar: calendar)
        async let active = dailySums(Self.activeEnergy, from: start, to: end, calendar: calendar)
        async let steps = dailySums(HKQuantityType(.stepCount), from: start, to: end, unit: .count(), calendar: calendar)
        let (r, a, s) = await (resting, active, steps)
        return (0..<count).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }.map {
            ActivityDay(date: $0, resting: r[$0], active: a[$0], steps: s[$0])
        }
    }

    /// Workouts that started since `start`, newest first.
    func workouts(since start: Date) async -> [WorkoutRecord] {
        guard isConnected, isAvailable else { return [] }
        let query = HKSampleQueryDescriptor(
            predicates: [.workout(HKQuery.predicateForSamples(withStart: start, end: nil))],
            sortDescriptors: [SortDescriptor(\.startDate, order: .reverse)])
        let workouts = (try? await query.result(for: store)) ?? []
        return workouts.map {
            WorkoutRecord(id: $0.uuid, start: $0.startDate, duration: $0.duration,
                          kcal: $0.statistics(for: Self.activeEnergy)?.sumQuantity()?.doubleValue(for: .kilocalorie()),
                          kind: WorkoutRecord.Kind($0.workoutActivityType))
        }
    }
}
