import AppIntents
import CoreGraphics
import Foundation
import SwiftData
import WidgetKit

/// What Siri and Shortcuts intents write with. Intents in the app target run in the app's process (started in the
/// background when needed), so they write the diary directly through `DiaryActions`. Tests swap in an in-memory
/// diary and a fixed clock.
@MainActor
enum IntentEnvironment {
    static var actions: @MainActor () -> DiaryActions = { DiaryActions(context: DiaryStore.shared.mainContext) }
    /// Brings in foods logged from the Quick log widget first, so totals count them and undo reaches them.
    static var importWidgetLogs: @MainActor (ModelContext) -> Void = { WidgetSync.importPending(into: $0) }
    /// Sends a weigh-in to Apple Health, as Weigh In does.
    static var saveWeightToHealth: @MainActor (BodyEntry) async -> Void = { entry in
        await AppleHealth.shared.saveBody(id: entry.id, date: entry.date, weightKg: entry.weightKg, bodyFat: entry.bodyFat)
    }

    /// Splits a sentence into foods (Apple Intelligence when available).
    static var understand: @MainActor (String) async -> SpokenMeal = { await MealUnderstanding.parse($0) }
    /// Reads a message in the Coach, knowing the meal so far. nil leaves it to the plain rules.
    static var read: @MainActor (String, [MealReading.Food]) async -> MealReading? = { await MealReading.read($0, meal: $1, patience: .seconds(25)) }
    /// Names the foods in a photo. nil when it couldn't be looked at.
    static var see: @MainActor (CGImage) async -> [String]? = { await PhotoReading.foods(in: $0, patience: .seconds(60)) }
    /// Answers a question in the Coach.
    static var reply: @MainActor (String, CoachReply.Facts) async -> String = { await CoachReply.answer($0, facts: $1) }
    /// Finds a restaurant Tally has no menu for, and reads its website (no network in tests).
    static var visitRestaurant: @MainActor (String) async -> RestaurantVisit? = { await RestaurantLookup.visit($0) }
    /// Whether to show what's about to be logged and wait for a yes (off in tests, which have no Siri).
    static var confirms = true
    /// Whether an intent may bring Tally to the front (off in tests).
    static var canOpenApp = true

    /// The diary writer, with the widget's queue brought in.
    static func ready() -> DiaryActions {
        let a = actions()
        importWidgetLogs(a.context)
        return a
    }

    /// What's left of today's goals, with Health's burned calories when connected.
    static func progress(_ actions: DiaryActions) async -> DayProgress {
        let (burned, connected) = await burnedToday()
        return actions.remaining(burned: burned, healthConnected: connected)
    }

    /// Runs after an intent writes the diary: widgets and notifications catch up even with no screen open.
    static var afterWrite: @MainActor (DiaryActions) async -> Void = { actions in
        IntentEffects.refreshWidgets(actions)
        await NotificationRefresh.run(context: actions.context, health: AppleHealth.shared)
    }
    /// Today's calories burned from Health, for "calories left" (nil without Health).
    static var burnedToday: @MainActor () async -> (burned: Burned?, connected: Bool) = {
        let health = AppleHealth.shared
        guard health.isConnected else { return (nil, false) }
        let today = Calendar.current.startOfDay(for: .now)
        return (await health.burned(on: [today])[today], true)
    }
}

@MainActor
enum IntentEffects {
    /// Updates today's widget numbers. With no screen open, `WidgetDriver` isn't running, so the saved snapshot's
    /// totals are brought up to date here; its goals (which can come from Health) stay as the app last worked out.
    static func refreshWidgets(_ actions: DiaryActions, defaults: UserDefaults = AppGroup.defaults) {
        if var snapshot = WidgetSnapshot.load(from: defaults)?.on(actions.now(), calendar: actions.calendar),
           snapshot.day == actions.today {
            let t = actions.totals().total
            snapshot.kcal = t.kcal.rounded()
            snapshot.eaten = .init(protein: t.protein.rounded(), carbs: t.carbs.rounded(), fat: t.fat.rounded())
            snapshot.save(to: defaults)
        }
        WidgetSync.saveQuickLists(actions.context, now: actions.now(), defaults: defaults)
        WidgetCenter.shared.reloadAllTimelines()
    }
}

/// Errors an intent says out loud.
enum TallyIntentError: Error, CustomLocalizedStringResourceConvertible {
    case foodNotFound
    case nothingToCopy(String)
    case nothingToUndo
    case badWeight
    case nothingToAdd
    case notUnderstood(String)

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .foodNotFound: "I couldn't find that food in Tally."
        case .nothingToCopy(let name): "There's nothing to copy from \(name)."
        case .nothingToUndo: "There's nothing to undo."
        case .badWeight: "That doesn't look like a weight."
        case .nothingToAdd: "Say how many calories, or some protein, carbs or fat."
        case .notUnderstood(let text): "I couldn't find \(text) in Tally. Try one food at a time, like \"a banana\"."
        }
    }
}
