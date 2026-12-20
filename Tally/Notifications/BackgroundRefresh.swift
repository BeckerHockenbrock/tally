import BackgroundTasks
import Foundation
import SwiftData

/// Keeps reminders going when Tally isn't opened for days: iOS wakes it now and then (it picks when, and never
/// after the app is swiped away in the app switcher) to plan the next week and look for a new grocery pack.
@MainActor
enum BackgroundRefresh {
    /// Also in Info.plist, under BGTaskSchedulerPermittedIdentifiers.
    nonisolated static let id = "com.tally.BeckerHockenbrock.refresh"
    nonisolated static let interval: TimeInterval = 12 * 3600
    /// After this many days with nothing logged or weighed, the reminders already planned run out and no more come.
    static let quietAfterDays = 14

    /// Asks iOS for the next wake-up, replacing any earlier request.
    static func schedule(now: Date = .now) {
        let request = BGAppRefreshTaskRequest(identifier: id)
        request.earliestBeginDate = now.addingTimeInterval(interval)
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            print("BackgroundRefresh: couldn't schedule: \(error)")  // Background App Refresh is off, or a simulator
        }
    }

    static func run(now: Date = .now) async {
        let context = DiaryStore.shared.mainContext
        let health = AppleHealth.shared
        schedule(now: now)
        // Reminders first: they matter more, and the network can use up the time iOS gives.
        let active = isActive(context: context, now: now)
        if active { await NotificationRefresh.run(context: context, health: health, now: now, keepToday: true) }
        await BrandedPack.shared.checkForUpdate(now: now)
        if active, BrandedPack.shared.updateAvailable, !Task.isCancelled {
            await NotificationRefresh.run(context: context, health: health, now: now, keepToday: true)
        }
    }

    /// Whether anything was logged or weighed lately, so someone who stopped using Tally isn't reminded forever.
    static func isActive(context: ModelContext, now: Date, pending: [PendingLog] = QuickLog.pending()) -> Bool {
        let start = now.addingTimeInterval(-Double(quietAfterDays) * 86_400)
        if pending.contains(where: { $0.date >= start }) { return true }
        let logs = (try? context.fetchCount(FetchDescriptor<LogEntry>(predicate: #Predicate { $0.date >= start }))) ?? 0
        if logs > 0 { return true }
        return ((try? context.fetchCount(FetchDescriptor<BodyEntry>(predicate: #Predicate { $0.date >= start }))) ?? 0) > 0
    }
}
