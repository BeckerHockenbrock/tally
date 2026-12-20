import Foundation
import OSLog
import SwiftData
import SwiftUI
import UIKit
import UserNotifications

/// Reads the diary into `NotificationFacts`, plans with `NotificationPlanner`, and brings iOS's pending
/// notifications in line with the plan. Run by `NotificationDriver` and after a notification action.
@MainActor
enum NotificationRefresh {
    private static let log = Logger(subsystem: "com.tally", category: "notifications")

    /// `keepToday`: leave today's reminders as they are and only plan later days. A background refresh does, since
    /// Health can't be read while the phone is locked and today's numbers would come out wrong.
    static func run(context: ModelContext, health: AppleHealth, now: Date = .now, keepToday: Bool = false) async {
        let center = UNUserNotificationCenter.current()
        let status = await center.notificationSettings().authorizationStatus
        let settings = NotificationSettings.load()
        log.info("Settings: dinner \(settings.meal(.dinner).time.hour):\(settings.meal(.dinner).time.minute), wrap-up \(settings.wrapUp.hour):\(settings.wrapUp.minute), status \(status.rawValue)")
        let wanted: [PlannedNotification]
        if status == .authorized || status == .provisional || status == .ephemeral {
            wanted = NotificationPlanner.plan(settings, facts: await facts(context: context, health: health, settings: settings, now: now))
        } else {
            wanted = []
        }
        // Replaced by a newer run (another diary change) or out of background time: don't apply a half-read plan.
        guard !Task.isCancelled else { return }
        await apply(wanted, center: center, keeping: keepToday ? now : nil)
        removeDeliveredReminders(context: context, center: center, now: now)
    }

    // MARK: Facts

    static func facts(context: ModelContext, health: AppleHealth, settings: NotificationSettings, now: Date = .now,
                      calendar: Calendar = .current) async -> NotificationFacts {
        let today = calendar.startOfDay(for: now)
        let start = calendar.date(byAdding: .day, value: -30, to: today) ?? today
        let entries = (try? context.fetch(FetchDescriptor<LogEntry>(predicate: #Predicate { $0.date >= start }))) ?? []

        var f = NotificationFacts(now: now)
        for e in entries { f.loggedMeals[calendar.startOfDay(for: e.date), default: []].insert(e.meal) }
        // Foods logged from the widget count before the app brings them in.
        for p in QuickLog.pending() { f.loggedMeals[calendar.startOfDay(for: p.date), default: []].insert(p.meal) }
        f.firstLogTimes = NotificationPlanner.firstLogTimes(entries.map { ($0.date, $0.meal) }, calendar: calendar)
        f.loggedRecently = !entries.isEmpty

        let todays = entries.filter { calendar.isDate($0.date, inSameDayAs: now) }
        f.eatenToday = todays.reduce(.zero) { $0 + $1.nutrition }
        let burned = await health.burned(on: [today])[today]
        f.goalsToday = DayGoals.read(burned: burned, healthConnected: health.isConnected)
        f.goalsLater = DayGoals.read(burned: nil, healthConnected: false)

        let saved = (try? context.fetch(FetchDescriptor<SavedMeal>())) ?? []
        for meal in Meal.allCases {
            guard let usual = SavedMeals.sorted(saved, for: meal).first(where: { $0.meal == meal }) else { continue }
            f.usualMeals[meal] = .init(id: usual.id, name: usual.name,
                                       kcal: usual.items.reduce(0) { $0 + $1.nutrition.kcal })
        }

        let plan = Stored<BodyPlan>(rawValue: UserDefaults.standard.string(forKey: BodyPlan.key) ?? "").value
        f.hasPlan = plan != nil
        f.nextCheckIn = plan?.lastCheckIn.flatMap { calendar.date(byAdding: .day, value: 7, to: $0.date) }
        if plan != nil {
            let body = (try? context.fetch(FetchDescriptor<BodyEntry>(predicate: #Predicate { $0.date >= today }))) ?? []
            f.weighedInToday = !body.isEmpty
            if !f.weighedInToday, health.isConnected {
                f.weighedInToday = await !health.bodyReadings(since: today).filter { $0.weightKg != nil }.isEmpty
            }
        }
        // Remembered only when it can be sent, so turning it on later still tells you.
        if settings.packOn, BrandedPack.shared.updateAvailable, let release = BrandedPack.shared.manifest?.release {
            f.packNotice = PackNotice.notice(for: release, now: now, calendar: calendar)
        }
        return f
    }

    // MARK: Scheduling

    /// Adds what's new or changed and removes what's no longer wanted, leaving the rest alone (and all of the day
    /// `keeping` is on).
    static func apply(_ wanted: [PlannedNotification], center: UNUserNotificationCenter, keeping: Date? = nil) async {
        func kept(_ id: String) -> Bool {
            keeping.map { NotificationPlanner.isReminder(id, on: $0, calendar: .current) } ?? false
        }
        let wanted = wanted.filter { !kept($0.id) }
        let pending = await center.pendingNotificationRequests()
            .filter { $0.identifier.hasPrefix("tally.") && !kept($0.identifier) }
        let current = Dictionary(pending.map { ($0.identifier, $0.content.userInfo["signature"] as? String) },
                                 uniquingKeysWith: { a, _ in a })
        let byID = Dictionary(wanted.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let stale = current.filter { id, sig in byID[id]?.signature != sig }.map(\.key)
        if !stale.isEmpty { center.removePendingNotificationRequests(withIdentifiers: stale) }
        let added = wanted.filter { current[$0.id] != $0.signature }
        log.info("Planned \(wanted.count), pending \(pending.count): removing \(stale.count), adding \(added.count)")
        for n in added {
            let trigger = UNCalendarNotificationTrigger(
                dateMatching: Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: n.date),
                repeats: false)
            do {
                try await center.add(UNNotificationRequest(identifier: n.id, content: content(n), trigger: trigger))
            } catch {
                log.error("Couldn't schedule \(n.id): \(error.localizedDescription)")
            }
        }
    }

    static func content(_ n: PlannedNotification) -> UNMutableNotificationContent {
        let c = UNMutableNotificationContent()
        c.title = n.title
        c.body = n.body
        c.categoryIdentifier = n.category
        c.threadIdentifier = "tally.\(n.kind.rawValue)"
        c.interruptionLevel = n.level == .passive ? .passive : .active
        c.relevanceScore = n.kind == .wrapUp ? 0.8 : 0.5
        if n.level == .active { c.sound = .default }
        var info: [String: String] = ["signature": n.signature, "route": n.route.rawValue, "kind": n.kind.rawValue]
        info["meal"] = n.meal?.rawValue
        info["usualMeal"] = n.usualMealID?.uuidString
        c.userInfo = info
        return c
    }

    /// A meal reminder still sitting in Notification Center goes once that meal is logged.
    private static func removeDeliveredReminders(context: ModelContext, center: UNUserNotificationCenter, now: Date) {
        let logged = DiaryActions(context: context).loggedMeals()
        guard !logged.isEmpty else { return }
        let key = NotificationPlanner.key(Calendar.current.startOfDay(for: now), calendar: .current)
        center.removeDeliveredNotifications(withIdentifiers: logged.map { "tally.meal.\($0.rawValue).\(key)" })
    }

    // MARK: Permission

    static func status() async -> UNAuthorizationStatus {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    /// Asks once; afterwards only Settings can change it.
    @discardableResult
    static func requestPermission() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }
}

/// The buttons on Tally's notifications, and what they do.
@MainActor
enum NotificationActions {
    static let logUsual = "tally.logUsual"
    static let copyYesterday = "tally.copyYesterday"
    static let addFood = "tally.addFood"
    static let logWeight = "tally.logWeight"

    static func register() {
        let usual = UNNotificationAction(identifier: logUsual, title: "Log usual", options: [],
                                         icon: UNNotificationActionIcon(systemImageName: "checkmark"))
        let copy = UNNotificationAction(identifier: copyYesterday, title: "Copy yesterday's", options: [],
                                        icon: UNNotificationActionIcon(systemImageName: "doc.on.doc"))
        let add = UNNotificationAction(identifier: addFood, title: "Add food", options: [.foreground],
                                       icon: UNNotificationActionIcon(systemImageName: "plus"))
        let weight = UNTextInputNotificationAction(
            identifier: logWeight, title: "Log weight", options: [],
            icon: UNNotificationActionIcon(systemImageName: "scalemass"),
            textInputButtonTitle: "Log", textInputPlaceholder: "Weight in \(BodyUnit.symbol)")

        var categories: Set<UNNotificationCategory> = []
        for id in NotificationPlanner.Category.allMeal {
            var actions: [UNNotificationAction] = []
            if id.contains(".usual") { actions.append(usual) }
            if id.contains(".copy") { actions.append(copy) }
            actions.append(add)
            categories.insert(UNNotificationCategory(identifier: id, actions: actions, intentIdentifiers: []))
        }
        categories.insert(UNNotificationCategory(identifier: NotificationPlanner.Category.wrapUp, actions: [add],
                                                 intentIdentifiers: []))
        categories.insert(UNNotificationCategory(identifier: NotificationPlanner.Category.nudge, actions: [add],
                                                 intentIdentifiers: []))
        categories.insert(UNNotificationCategory(identifier: NotificationPlanner.Category.weighIn, actions: [weight],
                                                 intentIdentifiers: []))
        for id in [NotificationPlanner.Category.checkIn, NotificationPlanner.Category.pack] {
            categories.insert(UNNotificationCategory(identifier: id, actions: [], intentIdentifiers: []))
        }
        UNUserNotificationCenter.current().setNotificationCategories(categories)
    }

    /// Runs a button (or a tap) on one of Tally's notifications.
    static func handle(action: String, info: [String: String], text: String?) async {
        let context = DiaryStore.shared.mainContext
        let actions = DiaryActions(context: context)
        let meal = info["meal"].flatMap(Meal.init(rawValue:))
        switch action {
        case logUsual:
            guard let id = info["usualMeal"].flatMap(UUID.init(uuidString:)) else { break }
            let saved = (try? context.fetch(FetchDescriptor<SavedMeal>(predicate: #Predicate { $0.id == id })))?.first
            if let saved { actions.logSavedMeal(saved, meal: meal) }
        case copyYesterday:
            guard let meal, let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: actions.today) else { break }
            actions.copyMeal(meal, from: yesterday)
        case logWeight:
            guard let value = text.flatMap(parseNumber), let entry = actions.logWeight(kg: BodyUnit.kg(value)) else { break }
            await AppleHealth.shared.saveBody(id: entry.id, date: entry.date, weightKg: entry.weightKg, bodyFat: nil)
        case addFood:
            AppRoute.request(.addFood, meal: meal)
        default:
            // A tap on the notification itself.
            if let screen = info["route"].flatMap(TallyScreen.init(rawValue:)) { AppRoute.request(screen, meal: meal) }
        }
        await NotificationRefresh.run(context: context, health: AppleHealth.shared)
    }

    /// "182,4" or "182.4 lb" → 182.4
    static func parseNumber(_ text: String) -> Double? {
        let cleaned = text.replacingOccurrences(of: ",", with: ".")
            .filter { $0.isNumber || $0 == "." }
        guard let v = Double(cleaned), v > 0 else { return nil }
        return v
    }
}

/// Sets up notifications at launch, so buttons work even when iOS starts Tally in the background for one.
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        MainActor.assumeIsolated { NotificationActions.register() }
        return true
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let action = response.actionIdentifier
        var info: [String: String] = [:]
        for (key, value) in response.notification.request.content.userInfo {
            if let key = key as? String, let value = value as? String { info[key] = value }
        }
        let text = (response as? UNTextInputNotificationResponse)?.userText
        await NotificationActions.handle(action: action, info: info, text: text)
    }

    /// While Tally is open, its reminders show as banners too (they're about what's on screen anyway).
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }
}

/// Re-plans notifications when the diary, saved meals, weigh-ins or settings change, and when the app comes to the
/// front (a new day, or permission changed in Settings).
struct NotificationDriver: View {
    @Environment(AppleHealth.self) private var health
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var phase
    @AppStorage(NotificationSettings.key) private var settings = ""
    @AppStorage(BodyPlan.key) private var plan = ""
    @Query private var recent: [LogEntry]
    @Query private var saved: [SavedMeal]
    @Query private var weighIns: [BodyEntry]
    @State private var activations = 0
    private let pack = BrandedPack.shared

    init() {
        let start = Calendar.current.date(byAdding: .day, value: -31, to: .now) ?? .distantPast
        _recent = Query(filter: #Predicate<LogEntry> { $0.date >= start })
        _weighIns = Query(filter: #Predicate<BodyEntry> { $0.date >= start })
    }

    var body: some View {
        Color.clear
            .task(id: fingerprint) {
                // Edits come in bursts (a saved meal is several entries); plan once they settle.
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                await NotificationRefresh.run(context: context, health: health)
            }
            .task(id: activations) { await pack.checkForUpdate() }
            .onChange(of: phase) { _, new in
                if new == .active { activations += 1 }
                if new == .background { BackgroundRefresh.schedule() }
            }
    }

    private var fingerprint: Int {
        var h = Hasher()
        for e in recent { h.combine(e.id); h.combine(e.date); h.combine(e.mealRaw); h.combine(e.kcal); h.combine(e.protein) }
        for m in saved { h.combine(m.id); h.combine(m.name); h.combine(m.mealRaw) }
        h.combine(weighIns.count)
        h.combine(settings)
        h.combine(plan)
        h.combine(activations)
        h.combine(health.isConnected)
        h.combine(pack.updateAvailable ? pack.manifest?.release : nil)
        return h.finalize()
    }
}
