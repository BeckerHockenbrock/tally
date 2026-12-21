import AppIntents
import Foundation
import WidgetKit

/// Screens the widgets and controls open Tally to.
enum TallyScreen: String, AppEnum {
    case today, addFood, search, scan, week, plan, expenditure, coach

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Screen"
    static let caseDisplayRepresentations: [TallyScreen: DisplayRepresentation] = [
        .today: "Today", .addFood: "Add food", .search: "Search foods", .scan: "Scan barcode", .week: "Week", .plan: "Plan",
        .expenditure: "Expenditure", .coach: "Coach",
    ]
}

/// Opens Tally to a screen. It runs in the app, which reads the request (see `AppRoute`).
struct OpenTallyIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Tally"
    static let description = IntentDescription(
        "Opens the Tally app to Today, Add food, search, the barcode scanner, the week, the plan, expenditure (calories burned) or the coach. It only shows a screen and logs nothing; to log food, use Log What I Ate.")
    static let openAppWhenRun = true

    @Parameter(title: "Screen", description: "The screen to show.", default: .today) var screen: TallyScreen

    static var parameterSummary: some ParameterSummary { Summary("Open \(\.$screen) in Tally") }

    init() {}
    init(_ screen: TallyScreen) { self.screen = screen }

    @MainActor
    func perform() async throws -> some IntentResult {
        AppRoute.request(screen)
        return .result()
    }
}

/// Hands a screen request to the app: saved for when it becomes active, and posted for when it already is.
enum AppRoute {
    static let key = "route.request"
    static let notification = Notification.Name("TallyOpenScreen")

    static let mealKey = "route.meal"
    static let queryKey = "route.query"

    /// `meal`: which meal Add Food opens on (a meal reminder's), instead of the one for the time of day.
    /// `query`: words to search for in Add Food (what Siri couldn't find).
    static func request(_ screen: TallyScreen, meal: Meal? = nil, query: String? = nil,
                        defaults: UserDefaults = AppGroup.defaults) {
        defaults.set(screen.rawValue, forKey: key)
        if let meal { defaults.set(meal.rawValue, forKey: mealKey) } else { defaults.removeObject(forKey: mealKey) }
        if let query { defaults.set(query, forKey: queryKey) } else { defaults.removeObject(forKey: queryKey) }
        NotificationCenter.default.post(name: notification, object: nil)
    }

    /// The waiting request, cleared so it's handled once.
    static func take(defaults: UserDefaults = AppGroup.defaults) -> (screen: TallyScreen, meal: Meal?, query: String?)? {
        guard let raw = defaults.string(forKey: key), let screen = TallyScreen(rawValue: raw) else { return nil }
        let meal = defaults.string(forKey: mealKey).flatMap(Meal.init(rawValue:))
        let query = defaults.string(forKey: queryKey)
        for k in [key, mealKey, queryKey] { defaults.removeObject(forKey: k) }
        return (screen, meal, query)
    }
}

/// The Quick log widget's one-tap log: last time's amount of a food, or a saved meal, to the current meal.
struct LogQuickItemIntent: AppIntent {
    static let title: LocalizedStringResource = "Log food"
    static let isDiscoverable = false

    @Parameter(title: "Item") var itemID: String

    init() {}
    init(itemID: String) { self.itemID = itemID }

    func perform() async throws -> some IntentResult {
        QuickLog.log(itemID: itemID)
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}

/// Undo for the Quick log widget's last tap, while the app hasn't picked it up yet.
struct UndoQuickLogIntent: AppIntent {
    static let title: LocalizedStringResource = "Undo log"
    static let isDiscoverable = false

    @Parameter(title: "Batch") var batch: String

    init() {}
    init(batch: UUID) { self.batch = batch.uuidString }

    func perform() async throws -> some IntentResult {
        if let id = UUID(uuidString: batch) { QuickLog.undo(batch: id) }
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}
