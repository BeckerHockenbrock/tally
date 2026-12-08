import Foundation
import HealthKit
import OSLog

/// Weight and body fat: weigh-ins from other apps (a smart scale) are read for the Plan, and
/// weigh-ins logged in Tally are written to Health, tagged with their entry's ID.
extension AppleHealth {
    static let bodyTypes: [HKQuantityType] = [HKQuantityType(.bodyMass), HKQuantityType(.bodyFatPercentage)]
    /// Metadata on the samples Tally writes: the `BodyEntry` ID.
    static let bodyEntryKey = "TallyBodyEntryID"
    private static let bodyLog = Logger(subsystem: "com.tally", category: "health.body")

    /// Connected before weight existed: Health still has to ask about weight and body fat.
    func needsBodyAccess() async -> Bool {
        guard isConnected, isAvailable else { return false }
        let status = try? await store.statusForAuthorizationRequest(toShare: Set(Self.bodyTypes), read: Set(Self.bodyTypes))
        return status == .shouldRequest
    }

    /// Weigh-ins in Health since `start`, leaving out the ones Tally wrote (those are in the diary).
    /// Weight and body fat samples recorded together (within a minute) become one reading.
    func bodyReadings(since start: Date) async -> [BodyReading] {
        guard isConnected, isAvailable else { return [] }
        let mass = await samples(.bodyMass, since: start).filter { $0.metadata?[Self.bodyEntryKey] == nil }
        let fat = await samples(.bodyFatPercentage, since: start).filter { $0.metadata?[Self.bodyEntryKey] == nil }

        var readings = mass.map {
            BodyReading(source: .health($0.uuid), date: $0.startDate,
                        weightKg: $0.quantity.doubleValue(for: .gramUnit(with: .kilo)), bodyFat: nil)
        }
        for sample in fat {
            let value = sample.quantity.doubleValue(for: .percent())
            if let i = readings.firstIndex(where: { $0.bodyFat == nil && abs($0.date.timeIntervalSince(sample.startDate)) < 60 }) {
                readings[i].bodyFat = value
            } else {
                readings.append(BodyReading(source: .health(sample.uuid), date: sample.startDate, weightKg: nil, bodyFat: value))
            }
        }
        return readings
    }

    private func samples(_ id: HKQuantityTypeIdentifier, since start: Date) async -> [HKQuantitySample] {
        let predicate = HKQuery.predicateForSamples(withStart: start, end: nil)
        let query = HKSampleQueryDescriptor(predicates: [.quantitySample(type: HKQuantityType(id), predicate: predicate)],
                                            sortDescriptors: [SortDescriptor(\.startDate)])
        return (try? await query.result(for: store)) ?? []
    }

    /// Whether Tally may write weight to Health.
    var canWriteBody: Bool {
        isAvailable && store.authorizationStatus(for: HKQuantityType(.bodyMass)) == .sharingAuthorized
    }

    /// Writes a weigh-in, replacing what Tally wrote for it before (after an edit).
    func saveBody(id: UUID, date: Date, weightKg: Double, bodyFat: Double?) async {
        guard isConnected, canWriteBody else { return }
        await deleteBody(id: id)
        let metadata: [String: Any] = [Self.bodyEntryKey: id.uuidString]
        var new = [HKQuantitySample(type: HKQuantityType(.bodyMass),
                                    quantity: HKQuantity(unit: .gramUnit(with: .kilo), doubleValue: weightKg),
                                    start: date, end: date, metadata: metadata)]
        if let bodyFat, store.authorizationStatus(for: HKQuantityType(.bodyFatPercentage)) == .sharingAuthorized {
            new.append(HKQuantitySample(type: HKQuantityType(.bodyFatPercentage),
                                        quantity: HKQuantity(unit: .percent(), doubleValue: bodyFat),
                                        start: date, end: date, metadata: metadata))
        }
        do {
            try await store.save(new)
        } catch {
            Self.bodyLog.error("Couldn't save a weigh-in to Health: \(error.localizedDescription)")
        }
    }

    /// Removes what Tally wrote for a weigh-in.
    func deleteBody(id: UUID) async {
        guard isConnected, isAvailable else { return }
        let predicate = HKQuery.predicateForObjects(withMetadataKey: Self.bodyEntryKey, allowedValues: [id.uuidString])
        for type in Self.bodyTypes {
            _ = try? await store.deleteObjects(of: type, predicate: predicate)
        }
    }
}
