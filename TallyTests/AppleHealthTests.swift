import Foundation
import HealthKit
import Testing
@testable import Tally

struct AppleHealthTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private var interval: DateInterval { DateInterval(start: start, duration: 86_400) }

    private func sample(_ field: HealthMacroField, _ value: Double, id: UUID = UUID(),
                        source: String = "other.app", date: Date? = nil) -> HealthMacroSample {
        let date = date ?? start.addingTimeInterval(100)
        return HealthMacroSample(id: id, sourceID: source, sourceName: source,
                                 start: date, end: date, field: field, value: value)
    }

    @Test func groupsSeparateNutrientSamplesWithoutMultiplyingCalories() throws {
        let entries = HealthNutritionEntry.group([
            sample(.calories, 320), sample(.protein, 20), sample(.carbs, 35), sample(.fat, 10)
        ], interval: interval, excludingSourceID: "tally")
        let entry = try #require(entries.first)
        #expect(entries.count == 1)
        #expect(entry.calories == 320)
        #expect(entry.nutrition.protein == 20)
        #expect(entry.nutrition.carbs == 35)
        #expect(entry.nutrition.fat == 10)
        #expect(DiaryTotals(entries: [], healthNutrition: entries).calories == 320)
    }

    @Test func filtersDuplicatesOwnWritesInvalidValuesAndAdjacentDays() {
        let protein = sample(.protein, 12)
        let entries = HealthNutritionEntry.group([
            protein, protein, sample(.protein, 100, source: "tally"),
            sample(.fat, .nan), sample(.carbs, .infinity), sample(.calories, -1),
            sample(.protein, 50, date: interval.start.addingTimeInterval(-1)),
            sample(.protein, 50, date: interval.end)
        ], interval: interval, excludingSourceID: "tally")
        #expect(entries.count == 1)
        #expect(entries.first?.nutrition.protein == 12)
        #expect(entries.first?.nutrition.fat == nil)
        #expect(entries.first?.calories == 48)
    }

    @Test func preservesMissingAndZeroValuesAndCombinesWithLocalFood() throws {
        let entries = HealthNutritionEntry.group([sample(.protein, 10), sample(.fat, 0)],
                                                 interval: interval, excludingSourceID: nil)
        let entry = try #require(entries.first)
        #expect(entry.nutrition.calories == nil)
        #expect(entry.nutrition.carbs == nil)
        #expect(entry.nutrition.fat == 0)
        let local = MacroEntry(protein: 5, carbs: 20, fat: 2)
        let totals = DiaryTotals(entries: [local], healthNutrition: entries)
        #expect(totals.protein == 15 && totals.carbs == 20 && totals.fat == 2)
        #expect(totals.calories == 158)
    }

    @Test func refreshSnapshotsReflectCorrectionsDeletionsAndRepeatedReads() {
        let original = [sample(.protein, 10), sample(.calories, 100)]
        let first = HealthNutritionEntry.group(original, interval: interval, excludingSourceID: nil)
        let repeated = HealthNutritionEntry.group(original, interval: interval, excludingSourceID: nil)
        #expect(DiaryTotals(entries: [], healthNutrition: first).calories == 100)
        #expect(DiaryTotals(entries: [], healthNutrition: repeated).calories == 100)
        let corrected = HealthNutritionEntry.group([sample(.protein, 5), sample(.calories, 50)],
                                                   interval: interval, excludingSourceID: nil)
        #expect(DiaryTotals(entries: [], healthNutrition: corrected).calories == 50)
        let deleted = HealthNutritionEntry.group([], interval: interval, excludingSourceID: nil)
        #expect(DiaryTotals(entries: [], healthNutrition: deleted).calories == 0)
    }

    @Test func keepsSourcesSeparateAndCombinesDifferentNutrientTimestamps() {
        let entries = HealthNutritionEntry.group([
            sample(.protein, 10), sample(.protein, 5, source: "second.app"),
            sample(.protein, 20, date: start.addingTimeInterval(200)),
            sample(.calories, 200, date: start.addingTimeInterval(201))
        ], interval: interval, excludingSourceID: nil)
        #expect(entries.count == 2)
        #expect(DiaryTotals(entries: [], healthNutrition: entries).protein == 35)
        #expect(DiaryTotals(entries: [], healthNutrition: entries).calories == 220)
    }

    @Test func healthDayBoundsRespectDaylightSavingChanges() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/Los_Angeles"))
        for (month, day, hours) in [(3, 8, 23), (11, 1, 25)] {
            let date = try #require(calendar.date(from: DateComponents(year: 2026, month: month, day: day)))
            let interval = try #require(calendar.dateInterval(of: .day, for: date))
            #expect(interval.duration == Double(hours * 3600))
            let entries = HealthNutritionEntry.group([
                sample(.protein, 1, date: interval.start),
                sample(.protein, 2, date: interval.end.addingTimeInterval(-1)),
                sample(.protein, 100, date: interval.end)
            ], interval: interval, excludingSourceID: nil)
            #expect(DiaryTotals(entries: [], healthNutrition: entries).protein == 3)
        }
    }

    @Test @MainActor func disconnectClearsPreferenceAndInvalidatesVisibleData() throws {
        let name = "AppleHealthTests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(true, forKey: "appleHealthReadingEnabled")
        let health = AppleHealthStore(defaults: defaults)
        #expect(health.isEnabled)
        let revision = health.revision
        health.disconnect()
        #expect(!health.isEnabled && health.revision > revision)
        #expect(!AppleHealthStore(defaults: defaults).isEnabled)
        #expect(AppleHealthStore.readTypes.count == 7)
    }
}
