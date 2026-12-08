import AppIntents
import Foundation
import WidgetKit

/// Screens the widgets and controls open Tally to.
enum TallyScreen: String, AppEnum {
    case today, addFood, search, scan, week

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Screen"
    static let caseDisplayRepresentations: [TallyScreen: DisplayRepresentation] = [
        .today: "Today", .addFood: "Add food", .search: "Search foods", .scan: "Scan barcode", .week: "Week",
    ]
}

/// Opens Tally to a screen. It runs in the app, which reads the request (see `AppRoute`).
struct OpenTallyIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Tally"
    static let description = IntentDescription("Opens Tally to Today, Add food, search, the barcode scanner or the week.")
    static let openAppWhenRun = true

    @Parameter(title: "Screen", default: .today) var screen: TallyScreen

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

    static func request(_ screen: TallyScreen, defaults: UserDefaults = AppGroup.defaults) {
        defaults.set(screen.rawValue, forKey: key)
        NotificationCenter.default.post(name: notification, object: nil)
    }

    /// The waiting request, cleared so it's handled once.
    static func take(defaults: UserDefaults = AppGroup.defaults) -> TallyScreen? {
        guard let raw = defaults.string(forKey: key) else { return nil }
        defaults.removeObject(forKey: key)
        return TallyScreen(rawValue: raw)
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
