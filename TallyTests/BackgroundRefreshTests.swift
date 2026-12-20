import Foundation
import SwiftData
import Testing
@testable import Tally

/// Reminders while Tally isn't opened, and hearing about a new grocery pack (M8 Phase D leftovers).
@MainActor
final class BackgroundRefreshTests {
    let suite = "BackgroundRefreshTests-\(UUID().uuidString)"
    let defaults: UserDefaults
    let calendar: Calendar
    /// Thu 3 Dec 2026, 14:00 in New York.
    let now: Date

    init() {
        defaults = UserDefaults(suiteName: suite)!
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/New_York")!
        calendar = cal
        now = cal.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: 14))!
    }

    deinit { UserDefaults().removePersistentDomain(forName: suite) }

    func manifest(_ release: String, schema: Int = 3, sha: String = String(repeating: "a", count: 64)) -> BrandedPackManifest {
        BrandedPackManifest(release: release, schemaVersion: schema, foods: 10, bytes: 100, sha256: sha)
    }

    func response(_ status: Int) -> URLResponse {
        HTTPURLResponse(url: PackUpdate.url, statusCode: status, httpVersion: nil, headerFields: nil)!
    }

    func days(_ n: Int) -> Date { calendar.date(byAdding: .day, value: n, to: now)! }

    // MARK: Background refresh

    @Test func theAppDeclaresItsBackgroundRefresh() {
        let ids = Bundle.main.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") as? [String]
        #expect(ids == [BackgroundRefresh.id])
        #expect(Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String] == ["fetch"])
        // The rest of Info.plist is still generated.
        #expect(Bundle.main.object(forInfoDictionaryKey: "NSCameraUsageDescription") != nil)
        #expect(Bundle.main.object(forInfoDictionaryKey: "NSHealthShareUsageDescription") != nil)
    }

    @Test func remindersStopAfterTwoQuietWeeks() throws {
        let container = try ModelContainer(for: LogEntry.self, UserFood.self, SavedMeal.self, BodyEntry.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = ModelContext(container)
        func active() -> Bool { BackgroundRefresh.isActive(context: context, now: now, pending: []) }
        #expect(!active())
        let n = Nutrition(kcal: 100, protein: 0, carbs: 0, fat: 0)
        context.insert(LogEntry(date: days(-15), meal: .lunch, quickAdd: "Old", nutrition: n))
        #expect(!active())
        // Someone who only weighs in still gets reminders.
        let weighIn = BodyEntry(date: days(-2), weightKg: 80, bodyFat: nil)
        context.insert(weighIn)
        #expect(active())
        context.delete(weighIn)
        #expect(!active())
        context.insert(LogEntry(date: days(-13), meal: .lunch, quickAdd: "Recent", nutrition: n))
        #expect(active())
    }

    @Test func todaysRemindersAreToldApartFromLaterOnes() {
        var f = NotificationFacts(now: now)
        f.goalsToday = DayGoals(kcal: 2000, protein: 150, carbs: 200, fat: 60)
        f.goalsLater = f.goalsToday
        f.hasPlan = true
        f.nextCheckIn = now
        f.packNotice = PackNotice(release: "2026-12-03", date: days(1))
        let all = NotificationPlanner.plan(NotificationSettings(), facts: f, calendar: calendar)
        #expect(all.contains { calendar.isDate($0.date, inSameDayAs: now) })
        for n in all where n.kind != .pack {
            #expect(NotificationPlanner.isReminder(n.id, on: now, calendar: calendar)
                    == calendar.isDate(n.date, inSameDayAs: now), "\(n.id)")
        }
    }

    // MARK: New grocery pack

    @Test func offersAPublishedPackOnlyWhenNewerAndReadable() {
        let bundled = manifest("2026-10-29.5")
        func best(_ m: BrandedPackManifest?) -> String? { PackUpdate.best(bundled: bundled, published: m)?.release }
        #expect(best(nil) == "2026-10-29.5")
        #expect(best(manifest("2026-10-29.10")) == "2026-10-29.10")
        #expect(best(manifest("2027-04-30")) == "2027-04-30")
        #expect(best(manifest("2026-10-29.4")) == "2026-10-29.5")
        #expect(best(manifest("2026-10-29")) == "2026-10-29.5")
        // Built for a newer Tally, or damaged.
        #expect(best(manifest("2027-04-30", schema: 4)) == "2026-10-29.5")
        #expect(best(manifest("2027-04-30/../x")) == "2026-10-29.5")
        #expect(best(manifest("2027-04-30", sha: "nope")) == "2026-10-29.5")
        #expect(BrandedPackManifest.bundled?.isValid == true)
    }

    @Test func checksOnceADayAndRemembersWhatItFound() async throws {
        let data = try JSONEncoder().encode(manifest("2027-04-30"))
        var calls = 0
        func check(_ date: Date, _ status: Int) async -> String? {
            await PackUpdate.check(now: date, defaults: defaults) { _ in
                calls += 1
                return (data, self.response(status))
            }?.release
        }
        // Server trouble or no connection isn't a check.
        #expect(await check(now, 503) == nil)
        #expect(await PackUpdate.check(now: now, defaults: defaults) { _ in throw URLError(.notConnectedToInternet) } == nil)
        #expect(await check(now, 200) == "2027-04-30")
        #expect(PackUpdate.loadPublished(defaults: defaults) == manifest("2027-04-30"))
        #expect(await check(now.addingTimeInterval(3600), 200) == nil)
        #expect(calls == 2)
        // No manifest in the latest release: nothing new, and what was found before stays.
        #expect(await check(days(1), 404) == nil)
        #expect(calls == 3)
        #expect(PackUpdate.loadPublished(defaults: defaults)?.release == "2027-04-30")
    }

    @Test func tellsYouOnceTheNextMorning() throws {
        func planned(_ date: Date, on: Bool = true, release: String = "2027-04-30") -> [PlannedNotification] {
            var s = NotificationSettings()
            s.packOn = on
            var f = NotificationFacts(now: date)
            f.packNotice = PackNotice.notice(for: release, now: date, calendar: calendar, defaults: defaults)
            return NotificationPlanner.plan(s, facts: f, calendar: calendar).filter { $0.kind == .pack }
        }
        let first = try #require(planned(now).first)
        #expect(first.date == calendar.date(bySettingHour: 10, minute: 0, second: 0, of: days(1)))
        #expect(first.route == .addFood)
        // Planned again later the same day: the same notification, so it isn't replaced.
        #expect(planned(now.addingTimeInterval(3600)).map(\.signature) == [first.signature])
        #expect(planned(now, on: false).isEmpty)
        // Sent: never again for this release, but a newer one gets its own.
        #expect(planned(days(2)).isEmpty)
        #expect(planned(days(2), release: "2027-04-30.2").count == 1)
    }
}
