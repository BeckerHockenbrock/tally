import Foundation

/// The App Group the app and its widgets share: the diary lives in its folder and the widget data in its defaults.
enum AppGroup {
    static let id = "group.com.tally.BeckerHockenbrock"

    /// Settings both the app and the widgets can read. Falls back to the app's own if the group is missing.
    static var defaults: UserDefaults { UserDefaults(suiteName: id) ?? .standard }

    /// The shared folder; nil when the build isn't signed with the App Group.
    static var containerURL: URL? { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: id) }
}

/// What the widgets show: one day's totals and goals. The app writes it whenever they change.
/// The day's goal can come from Apple Health, which widgets can't read reliably, so the app works it out.
struct WidgetSnapshot: Codable, Equatable, Sendable {
    struct Macros: Codable, Equatable, Sendable {
        var protein, carbs, fat: Double
        static let zero = Macros(protein: 0, carbs: 0, fat: 0)
    }

    /// The start of the day these numbers are for.
    var day: Date
    var kcal: Double
    var eaten: Macros
    var kcalGoal: Double
    var macroGoals: Macros
    /// The goals a new day starts with, shown after midnight until the app runs again. With Health's
    /// maintenance goal that's the resting calories with no activity yet.
    var nextKcalGoal: Double
    var nextMacroGoals: Macros

    static let kind = "CaloriesLeft"
    /// The small Calories & macros widget, which reads the same numbers.
    static let macrosKind = "CaloriesMacros"
    static let key = "widget.snapshot"

    var left: Double { kcalGoal - kcal }
    var isOver: Bool { kcal > kcalGoal }
    /// How much of the goal is eaten, 0...1.
    var progress: Double { kcalGoal > 0 ? min(1, max(0, kcal / kcalGoal)) : 0 }

    /// This snapshot as of `date`. On a later day nothing is eaten yet and the next day's goals apply.
    func on(_ date: Date, calendar: Calendar = .current) -> WidgetSnapshot {
        let start = calendar.startOfDay(for: date)
        guard start > day else { return self }
        return WidgetSnapshot(day: start, kcal: 0, eaten: .zero, kcalGoal: nextKcalGoal, macroGoals: nextMacroGoals,
                              nextKcalGoal: nextKcalGoal, nextMacroGoals: nextMacroGoals)
    }

    static func load(from defaults: UserDefaults = AppGroup.defaults) -> WidgetSnapshot? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(WidgetSnapshot.self, from: data)
    }

    /// Saves it, and says whether anything changed (so widgets only reload when they need to).
    @discardableResult
    func save(to defaults: UserDefaults = AppGroup.defaults) -> Bool {
        guard Self.load(from: defaults) != self, let data = try? JSONEncoder().encode(self) else { return false }
        defaults.set(data, forKey: Self.key)
        return true
    }

    /// Before the app has ever run: the default goals with nothing eaten.
    static func empty(on date: Date = .now, calendar: Calendar = .current) -> WidgetSnapshot {
        let goals = Macros(protein: 150, carbs: 230, fat: 75)
        return WidgetSnapshot(day: calendar.startOfDay(for: date), kcal: 0, eaten: .zero, kcalGoal: 2200,
                              macroGoals: goals, nextKcalGoal: 2200, nextMacroGoals: goals)
    }

    /// For the widget gallery and previews.
    static let sample = WidgetSnapshot(day: Calendar.current.startOfDay(for: .now), kcal: 1420,
                                       eaten: Macros(protein: 96, carbs: 152, fat: 48), kcalGoal: 2050,
                                       macroGoals: Macros(protein: 150, carbs: 210, fat: 70),
                                       nextKcalGoal: 2050, nextMacroGoals: Macros(protein: 150, carbs: 210, fat: 70))
}

extension Double {
    /// Whole kcal with grouping, e.g. "2,180".
    var kcalText: String { Int(rounded()).formatted() }
}
