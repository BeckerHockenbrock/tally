import Foundation
import HealthKit
import Testing
@testable import Tally

/// Turning diary entries into Health samples, and deciding what a sync adds and removes.
struct HealthFoodTests {
    let date = Date(timeIntervalSince1970: 1_796_000_000)

    func entry(_ kcal: Double = 200, fiber: Double? = nil, sodium: Double? = nil, name: String = "Oatmeal") -> HealthFood.Entry {
        HealthFood.Entry(id: UUID(), date: date, name: name,
                         nutrition: Nutrition(kcal: kcal, protein: 10, carbs: 30, fat: 5, fiber: fiber, sugar: nil, sodium: sodium))
    }

    /// What a sync would find in Health after saving `e`.
    func saved(_ e: HealthFood.Entry, version: String? = nil) -> [HealthFood.Saved<String>] {
        HealthFood.quantities(e).map {
            HealthFood.Saved(entryID: e.id.uuidString, version: version ?? HealthFood.version(e), sample: "\(e.id)-\($0.type.rawValue)")
        }
    }

    @Test func quantitiesSkipMissingNutrients() {
        let q = HealthFood.quantities(entry(fiber: 4, sodium: 120))
        #expect(q.map(\.type) == [.dietaryEnergyConsumed, .dietaryProtein, .dietaryCarbohydrates, .dietaryFatTotal,
                                  .dietaryFiber, .dietarySodium])
        #expect(q.last?.unit == .gramUnit(with: .milli))
        #expect(q.last?.value == 120)
        #expect(HealthFood.quantities(entry()).count == 4)
    }

    @Test func newEntriesAreWritten() {
        let a = entry(), b = entry(300)
        let plan = HealthFood.plan(want: [a, b], have: [HealthFood.Saved<String>]())
        #expect(Set(plan.write.map(\.id)) == [a.id, b.id])
        #expect(plan.delete.isEmpty)
    }

    @Test func unchangedEntriesAreLeftAlone() {
        let a = entry(fiber: 3)
        let plan = HealthFood.plan(want: [a], have: saved(a))
        #expect(plan.write.isEmpty)
        #expect(plan.delete.isEmpty)
    }

    @Test func editedEntriesAreReplaced() {
        let old = entry(200)
        let edited = HealthFood.Entry(id: old.id, date: old.date, name: old.name,
                                      nutrition: Nutrition(kcal: 350, protein: 10, carbs: 30, fat: 5))
        let plan = HealthFood.plan(want: [edited], have: saved(old))
        #expect(plan.write.map(\.id) == [old.id])
        #expect(plan.delete.count == 4)
    }

    @Test func deletedEntriesAreRemoved() {
        let gone = entry(), kept = entry(500)
        let plan = HealthFood.plan(want: [kept], have: saved(gone) + saved(kept))
        #expect(plan.write.isEmpty)
        #expect(Set(plan.delete) == Set(saved(gone).map(\.sample)))
    }

    @Test func partialOrDuplicateSavesAreRedone() {
        let a = entry(), b = entry(400)
        let partial = Array(saved(a).prefix(2))
        let doubled = saved(b) + saved(b)
        let plan = HealthFood.plan(want: [a, b], have: partial + doubled)
        #expect(Set(plan.write.map(\.id)) == [a.id, b.id])
        #expect(plan.delete.count == 2 + 8)
    }

    @Test func samplesWithoutAnEntryIDAreRemoved() {
        let stray = HealthFood.Saved<String>(entryID: nil, version: nil, sample: "stray")
        let plan = HealthFood.plan(want: [], have: [stray])
        #expect(plan.delete == ["stray"])
    }

    @Test func versionFollowsNameTimeAndNumbers() {
        let a = entry()
        #expect(HealthFood.version(a) == HealthFood.version(HealthFood.Entry(id: UUID(), date: a.date, name: a.name, nutrition: a.nutrition)))
        #expect(HealthFood.version(a) != HealthFood.version(entry(name: "Porridge")))
        #expect(HealthFood.version(a) != HealthFood.version(entry(fiber: 2)))
        let moved = HealthFood.Entry(id: a.id, date: a.date.addingTimeInterval(3600), name: a.name, nutrition: a.nutrition)
        #expect(HealthFood.version(a) != HealthFood.version(moved))
    }

    @MainActor @Test func samplesCarryTheEntry() {
        let a = entry(sodium: 90)
        let samples = HealthFood.samples(a)
        #expect(samples.count == 5)
        for s in samples {
            #expect(s.metadata?[HealthFood.entryKey] as? String == a.id.uuidString)
            #expect(s.metadata?[HKMetadataKeyFoodType] as? String == "Oatmeal")
            #expect(s.startDate == a.date)
        }
        let energy = samples.first { $0.quantityType == HKQuantityType(.dietaryEnergyConsumed) }
        #expect(energy?.quantity.doubleValue(for: .kilocalorie()) == 200)
    }
}
