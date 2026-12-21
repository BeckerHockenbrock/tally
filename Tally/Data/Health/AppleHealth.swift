import Foundation
import HealthKit
import Observation
import OSLog
import SwiftData

/// Apple Health: reads calories burned (active and resting) and sends logged food to Health. Weight and
/// body fat go both ways (see AppleHealth+Body.swift).
@Observable @MainActor
final class AppleHealth {
    enum Keys {
        static let connected = "health.connected"
        static let sendFood = "health.sendFood"
        /// Read by Today with @AppStorage: add the day's active calories to the calorie goal.
        static let addExercise = "health.addExercise"
        /// Read by Today with @AppStorage: each day's goal is the calories burned that day (maintenance).
        static let maintenance = "health.maintenance"
        /// kcal added to maintenance for the goal: negative to lose weight, positive to gain.
        static let maintenanceAdjust = "health.maintenanceAdjust"
    }

    let isAvailable = HKHealthStore.isHealthDataAvailable()

    /// The person went through Connect. Read access can't be checked (HealthKit hides it), so this
    /// only means Tally should try.
    private(set) var isConnected: Bool {
        didSet { defaults.set(isConnected, forKey: Keys.connected) }
    }
    var sendsFood: Bool {
        didSet {
            defaults.set(sendsFood, forKey: Keys.sendFood)
            if sendsFood { requestSync() }
        }
    }
    private(set) var isRequestingAccess = false
    /// Bumped when Health's calories burned may have changed, so views showing them read again.
    private(set) var activityRevision = 0
    /// Bumped when Health's weight or body fat may have changed, so the Plan reads them again.
    var bodyRevision = 0
    private(set) var lastSync: Date?
    private(set) var syncError: String?
    private(set) var isRemoving = false

    let store = HKHealthStore()
    private let defaults: UserDefaults
    private var observers: [HKObserverQuery] = []
    private var context: ModelContext?
    private var pendingSync: Task<Void, Never>?
    private var isSyncing = false
    private var syncAgain = false

    private static let log = Logger(subsystem: "com.tally", category: "health")
    static let activeEnergy = HKQuantityType(.activeEnergyBurned)
    static let restingEnergy = HKQuantityType(.basalEnergyBurned)
    static var writeTypes: Set<HKSampleType> { Set(HealthFood.types.map { HKQuantityType($0) } + bodyTypes) }
    /// Reading the food types too lets a sync always see what it saved before.
    static var readTypes: Set<HKObjectType> {
        Set(HealthFood.types.map { HKQuantityType($0) } + [activeEnergy, restingEnergy] + bodyTypes + profileTypes + activityTypes)
    }

    /// The app's one instance, shared by the scene and notification actions.
    static let shared = AppleHealth()

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: [Keys.sendFood: true])
        isConnected = defaults.bool(forKey: Keys.connected)
        sendsFood = defaults.bool(forKey: Keys.sendFood)
        if isConnected { startObserving() }
    }

    // MARK: Access

    /// Asks for access. Also used when already connected: Health then only asks about types it
    /// hasn't asked about yet (resting calories, for people who connected before maintenance existed).
    func connect() async {
        guard isAvailable, !isRequestingAccess else { return }
        isRequestingAccess = true
        defer { isRequestingAccess = false }
        do {
            try await store.requestAuthorization(toShare: Self.writeTypes, read: Self.readTypes)
            isConnected = true
            syncError = nil
            startObserving()
            activityRevision += 1
            bodyRevision += 1
            requestSync(after: .zero)
        } catch {
            syncError = error.localizedDescription
        }
    }

    /// Stops reading and sending. What Tally already sent stays in Health (see `removeSentFood`).
    func disconnect() {
        isConnected = false
        observers.forEach(store.stop)
        observers = []
        pendingSync?.cancel()
        activityRevision += 1
        bodyRevision += 1
    }

    /// Whether the person let Tally write food. Unlike reading, HealthKit does say this.
    var canWriteFood: Bool {
        isAvailable && store.authorizationStatus(for: HKQuantityType(.dietaryEnergyConsumed)) == .sharingAuthorized
    }

    // MARK: Calories burned

    /// Calories burned on each of `days` (today's resting calories projected to the whole day; see
    /// `CalorieGoal.burned`). Days with no data, or no read access, are left out.
    func burned(on days: [Date], calendar: Calendar = .current) async -> [Date: Burned] {
        guard isConnected, isAvailable, let first = days.min(), let last = days.max(),
              let start = calendar.date(byAdding: .day, value: -7, to: calendar.startOfDay(for: first)),
              let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: last))
        else { return [:] }
        async let active = dailySums(Self.activeEnergy, from: start, to: end, calendar: calendar)
        async let resting = dailySums(Self.restingEnergy, from: start, to: end, calendar: calendar)
        return await CalorieGoal.burned(days: days, active: active, resting: resting, now: .now, calendar: calendar)
    }

    /// kcal per day in `[start, end)`, keyed by the start of the day.
    func dailySums(_ type: HKQuantityType, from start: Date, to end: Date, unit: HKUnit = .kilocalorie(),
                   calendar: Calendar) async -> [Date: Double] {
        let query = HKStatisticsCollectionQueryDescriptor(
            predicate: .quantitySample(type: type, predicate: HKQuery.predicateForSamples(withStart: start, end: end)),
            options: .cumulativeSum, anchorDate: start, intervalComponents: DateComponents(day: 1))
        guard let collection = try? await query.result(for: store) else { return [:] }
        var out: [Date: Double] = [:]
        for stats in collection.statistics() {
            if let value = stats.sumQuantity()?.doubleValue(for: unit) {
                out[calendar.startOfDay(for: stats.startDate)] = value
            }
        }
        return out
    }

    private func startObserving() {
        guard isAvailable, observers.isEmpty else { return }
        let activity = HKObserverQuery(sampleType: Self.activeEnergy, predicate: nil) { [weak self] _, done, error in
            done()
            guard error == nil else { return }
            Task { @MainActor in self?.activityRevision += 1 }
        }
        let body = HKObserverQuery(sampleType: HKQuantityType(.bodyMass), predicate: nil) { [weak self] _, done, error in
            done()
            guard error == nil else { return }
            Task { @MainActor in self?.bodyRevision += 1 }
        }
        observers = [activity, body]
        observers.forEach(store.execute)
    }

    /// The app came to the front: today's numbers may have moved, and the sync window with the date.
    func becameActive() {
        guard isConnected else { return }
        activityRevision += 1
        bodyRevision += 1
        requestSync(after: .zero)
    }

    // MARK: Sending food

    /// Gives the store the diary to read from. Call once from the view tree.
    func attach(_ context: ModelContext) {
        self.context = context
    }

    /// Syncs soon. Calls within the delay are folded into one sync.
    func requestSync(after delay: Duration = .seconds(1)) {
        guard isConnected, sendsFood, context != nil else { return }
        pendingSync?.cancel()
        pendingSync = Task {
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            await syncNow()
        }
    }

    /// Brings Health in line with the diary for the last `HealthFood.windowDays` days.
    func syncNow() async {
        guard isConnected, sendsFood, let context else { return }
        if isSyncing { syncAgain = true; return }
        isSyncing = true
        defer { isSyncing = false }
        repeat {
            syncAgain = false
            await syncOnce(context)
        } while syncAgain
    }

    private func syncOnce(_ context: ModelContext) async {
        guard canWriteFood else {
            syncError = "Tally isn't allowed to write food to Health."
            return
        }
        let start = HealthFood.windowStart(), end = HealthFood.windowEnd()
        let fetch = FetchDescriptor<LogEntry>(predicate: #Predicate { $0.date >= start && $0.date < end })
        let entries = ((try? context.fetch(fetch)) ?? []).map(HealthFood.Entry.init)
        do {
            let saved = try await savedSamples(from: start, to: end)
            let plan = HealthFood.plan(want: entries, have: saved.map {
                HealthFood.Saved(entryID: $0.metadata?[HealthFood.entryKey] as? String,
                                 version: $0.metadata?[HealthFood.versionKey] as? String, sample: $0)
            })
            if !plan.delete.isEmpty { try await store.delete(plan.delete) }
            let new = plan.write.flatMap(HealthFood.samples)
            if !new.isEmpty { try await store.save(new) }
            lastSync = .now
            syncError = nil
            Self.log.info("Health sync: \(entries.count) entries, wrote \(plan.write.count), removed \(plan.delete.count) samples")
        } catch {
            syncError = error.localizedDescription
            Self.log.error("Health sync failed: \(error.localizedDescription)")
        }
    }

    /// Every food sample Tally saved, in `[start, end)` or all time.
    private func savedSamples(from start: Date? = nil, to end: Date? = nil) async throws -> [HKQuantitySample] {
        var predicates = [HKQuery.predicateForObjects(from: .default())]
        if start != nil || end != nil {
            predicates.append(HKQuery.predicateForSamples(withStart: start, end: end))
        }
        let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: predicates)
        var out: [HKQuantitySample] = []
        for type in HealthFood.types {
            let query = HKSampleQueryDescriptor(
                predicates: [.quantitySample(type: HKQuantityType(type), predicate: predicate)], sortDescriptors: [])
            out += try await query.result(for: store)
        }
        return out
    }

    /// Removes all the food Tally ever sent to Health (not other apps' data).
    func removeSentFood() async {
        guard isAvailable, !isRemoving else { return }
        isRemoving = true
        defer { isRemoving = false }
        do {
            let samples = try await savedSamples()
            if !samples.isEmpty { try await store.delete(samples) }
            syncError = nil
        } catch {
            syncError = error.localizedDescription
        }
    }
}
