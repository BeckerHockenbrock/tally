import Foundation
import SwiftData

/// The one place that writes the diary for things outside a screen: Siri and Shortcuts, notification actions,
/// widget imports, and the screens' one-tap logs. It wraps the data helpers (`FoodLibrary`, `SavedMeals`,
/// `MealCopy`) and remembers the last thing it logged, so "undo my last log" works from anywhere.
///
/// Logging the same as a screen does matters: last time's amount, the meal for the time of day, timestamps
/// that keep a day in order, and Health and the widgets catching up through their drivers.
@MainActor
struct DiaryActions {
    let context: ModelContext
    var defaults: UserDefaults = .standard
    var calendar: Calendar = .current
    var now: () -> Date = { .now }

    /// What one action logged: every entry of it, so undo removes the whole saved meal or copied meal.
    struct Logged: Codable, Hashable, Sendable {
        var entryIDs: [UUID]
        /// "Banana", "My Chipotle bowl", "Yesterday's lunch"
        var name: String
        var meal: Meal
        var kcal: Double
        var date: Date

        /// "Added Banana to Breakfast · 105 kcal"
        var summary: String { "Added \(name) to \(meal.title) · \(Int(kcal.rounded())) kcal" }
    }

    static let lastLoggedKey = "diary.lastLogged"

    // MARK: Logging

    /// Logs a food by its source ID. Without an amount it's last time's (or the default serving), like the
    /// one-tap "+" in Add Food. `unit` is a portion label ("1 cup", "large"); an unknown one falls back.
    func logFood(sourceID: String, quantity: Double? = nil, unit: String? = nil, meal: Meal? = nil,
                 day: Date? = nil) async -> Logged? {
        guard let food = await FoodLibrary.detail(sourceID: sourceID, context: context) else { return nil }
        let last = quantity == nil ? FoodUsage.load(context, now: now()).last(sourceID) : nil
        let start = food.startingAmount(quantity: quantity ?? last?.quantity, unit: unit ?? last?.unitLabel)
        return log(food, quantity: start.quantity, portion: start.portion, meal: meal, day: day)
    }

    /// Logs a food with an amount the caller picked.
    @discardableResult
    func log(_ food: FoodDetail, quantity: Double, portion: Portion, meal: Meal? = nil, day: Date? = nil) -> Logged {
        let entry = FoodLibrary.log(food, quantity: quantity, portion: portion, meal: meal ?? currentMeal,
                                    day: day ?? today, context: context, now: now(), calendar: calendar)
        return finish([entry], name: entry.name)
    }

    /// Logs several foods at once ("two eggs and toast"), a second apart so they stay in order. One undo removes
    /// them all. `name` defaults to "Egg & toast" style.
    @discardableResult
    func logFoods(_ items: [(food: FoodDetail, quantity: Double, portion: Portion)], meal: Meal? = nil,
                  day: Date? = nil, name: String? = nil) -> Logged? {
        guard !items.isEmpty else { return nil }
        let entries = items.enumerated().map { i, item in
            FoodLibrary.log(item.food, quantity: item.quantity, portion: item.portion, meal: meal ?? currentMeal,
                            day: day ?? today, context: context, now: now().addingTimeInterval(Double(i)),
                            calendar: calendar)
        }
        return finish(entries, name: name ?? Self.listName(entries.map(\.name)))
    }

    /// "Egg", "Egg & toast", "Egg, toast & coffee"
    static func listName(_ names: [String]) -> String {
        switch names.count {
        case 0: ""
        case 1: names[0]
        default: names.dropLast().joined(separator: ", ") + " & " + names.last!
        }
    }

    /// Logs every food of a saved meal. Without a meal it goes to the meal for the time of day.
    @discardableResult
    func logSavedMeal(_ saved: SavedMeal, meal: Meal? = nil, day: Date? = nil) -> Logged? {
        let entries = SavedMeals.log(saved, to: day ?? today, meal: meal ?? currentMeal, context: context,
                                     now: now(), calendar: calendar)
        guard !entries.isEmpty else { return nil }
        return finish(entries, name: saved.name)
    }

    /// Calories and macros with no food behind them. Calories fill in from the macros (4/4/9) when 0.
    @discardableResult
    func quickAdd(_ nutrition: Nutrition, name: String? = nil, meal: Meal? = nil, day: Date? = nil) -> Logged? {
        var n = nutrition
        if n.kcal <= 0 { n.kcal = Goals.kcal(protein: n.protein, carbs: n.carbs, fat: n.fat) }
        guard n.kcal > 0 else { return nil }
        let trimmed = name?.trimmingCharacters(in: .whitespaces) ?? ""
        let title = trimmed.isEmpty ? QuickAddView.defaultName : trimmed
        let entry = LogEntry(date: LogEntry.timestamp(on: day ?? today, now: now(), calendar: calendar),
                             meal: meal ?? currentMeal, quickAdd: title, nutrition: n)
        context.insert(entry)
        return finish([entry], name: title)
    }

    /// Copies a meal from one day to another ("log yesterday's lunch again"). Nothing to copy → nil.
    @discardableResult
    func copyMeal(_ meal: Meal, from source: Date, to target: Meal? = nil, on day: Date? = nil) -> Logged? {
        let entries = MealCopy.entries(on: source, meal: meal, context: context, calendar: calendar)
        guard !entries.isEmpty else { return nil }
        let to = target ?? meal
        let copies = MealCopy.copy(entries, to: day ?? today, meal: to, context: context, now: now(),
                                   calendar: calendar)
        return finish(copies, name: Self.copyName(meal, from: source, now: now(), calendar: calendar))
    }

    /// Records entries logged elsewhere (the widget queue) as the last log, so undo reaches them too.
    func recordLogged(_ entries: [LogEntry], name: String) {
        guard !entries.isEmpty else { return }
        _ = finish(entries, name: name)
    }

    // MARK: Undo

    /// Removes what `logged` added. Entries already deleted are skipped. Returns how many were removed.
    @discardableResult
    func undo(_ logged: Logged) -> Int {
        let ids = logged.entryIDs
        let found = (try? context.fetch(FetchDescriptor<LogEntry>(predicate: #Predicate { ids.contains($0.id) }))) ?? []
        found.forEach(context.delete)
        save()
        if lastLogged?.entryIDs == ids { defaults.removeObject(forKey: Self.lastLoggedKey) }
        return found.count
    }

    /// The last thing logged through these actions, if any of it is still in the diary.
    var lastLogged: Logged? {
        defaults.data(forKey: Self.lastLoggedKey).flatMap { try? JSONDecoder().decode(Logged.self, from: $0) }
    }

    /// Undoes the last log. nil when there's nothing left to undo.
    func undoLast() -> Logged? {
        guard let last = lastLogged else { return nil }
        return undo(last) > 0 ? last : nil
    }

    // MARK: Weigh-ins

    /// Saves a weigh-in. The caller sends it to Health (`AppleHealth.saveBody`), as Weigh In does.
    @discardableResult
    func logWeight(kg: Double, bodyFat: Double? = nil, date: Date? = nil) -> BodyEntry? {
        guard kg > 0, kg < 700 else { return nil }
        let entry = BodyEntry(date: date ?? now(), weightKg: kg, bodyFat: bodyFat)
        context.insert(entry)
        save()
        return entry
    }

    // MARK: Reading

    /// A day's totals and how many entries it has.
    func totals(on day: Date? = nil) -> DiaryStats.Day {
        let d = calendar.startOfDay(for: day ?? today)
        let entries = (try? context.fetch(LogEntry.day(d, calendar: calendar))) ?? []
        return DiaryStats.totals(entries, calendar: calendar)[d] ?? DiaryStats.Day(date: d, total: .zero, entries: 0)
    }

    /// The meals of a day that have something logged.
    func loggedMeals(on day: Date? = nil) -> Set<Meal> {
        let entries = (try? context.fetch(LogEntry.day(day ?? today, calendar: calendar))) ?? []
        return Set(entries.map(\.meal))
    }

    /// What's left of the day's goals (negative when over). `burned` is the day's calories burned from Health,
    /// as Today reads it; nil uses the fixed goal.
    func remaining(on day: Date? = nil, burned: Burned? = nil, healthConnected: Bool) -> DayProgress {
        let goals = DayGoals.read(burned: burned, healthConnected: healthConnected, defaults: defaults)
        return DayProgress(eaten: totals(on: day).total, goals: goals)
    }

    // MARK: Helpers

    var today: Date { calendar.startOfDay(for: now()) }
    var currentMeal: Meal { Meal.current(at: now(), calendar: calendar) }

    private func finish(_ entries: [LogEntry], name: String) -> Logged {
        let logged = Logged(entryIDs: entries.map(\.id), name: name, meal: entries.first?.meal ?? currentMeal,
                            kcal: entries.reduce(0) { $0 + $1.nutrition.kcal }, date: now())
        if let data = try? JSONEncoder().encode(logged) { defaults.set(data, forKey: Self.lastLoggedKey) }
        save()
        return logged
    }

    private func save() {
        do { try context.save() } catch { print("DiaryActions: couldn't save: \(error)") }
    }

    /// "Yesterday's lunch", "Monday's dinner", "Lunch on Dec 1"
    static func copyName(_ meal: Meal, from day: Date, now: Date, calendar: Calendar) -> String {
        let meal = meal == .snacks ? "snacks" : meal.rawValue
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: day),
                                           to: calendar.startOfDay(for: now)).day ?? 0
        switch days {
        case 0: return "Today's \(meal)"
        case 1: return "Yesterday's \(meal)"
        case 2..<7:
            let f = DateFormatter()
            f.calendar = calendar
            f.timeZone = calendar.timeZone
            f.setLocalizedDateFormatFromTemplate("EEEE")
            return "\(f.string(from: day))'s \(meal)"
        default:
            let f = DateFormatter()
            f.calendar = calendar
            f.timeZone = calendar.timeZone
            f.setLocalizedDateFormatFromTemplate("MMMd")
            return "\(meal.capitalized) on \(f.string(from: day))"
        }
    }
}

/// A day's calorie and macro goals, worked out the same way as Today (`GoalSettings`), for code outside views.
struct DayGoals: Hashable, Sendable {
    var kcal: Double
    var protein: Double
    var carbs: Double
    var fat: Double

    static func read(burned: Burned?, healthConnected: Bool, defaults: UserDefaults = .standard) -> DayGoals {
        func value(_ key: String) -> Double {
            defaults.object(forKey: key) == nil ? Goals.defaults[key]! : defaults.double(forKey: key)
        }
        let fixed = value(Goals.kcalKey)
        let mode: CalorieGoal.Mode = healthConnected
            ? CalorieGoal.mode(maintenance: defaults.bool(forKey: AppleHealth.Keys.maintenance),
                               addExercise: defaults.bool(forKey: AppleHealth.Keys.addExercise),
                               adjust: defaults.double(forKey: AppleHealth.Keys.maintenanceAdjust))
            : .fixed
        let kcal = CalorieGoal.goal(fixed: fixed, burned: burned, mode: mode)
        let percent = defaults.string(forKey: Goals.macroModeKey) == Goals.MacroMode.percent.rawValue
        let scale = macroScale(percent: percent, goal: kcal, fixed: fixed)
        return DayGoals(kcal: kcal, protein: value(Goals.proteinKey) * scale, carbs: value(Goals.carbsKey) * scale,
                        fat: value(Goals.fatKey) * scale)
    }

    /// Macros set as % of calories follow the day's calorie goal; grams stay put.
    static func macroScale(percent: Bool, goal: Double, fixed: Double) -> Double {
        percent && fixed > 0 ? goal / fixed : 1
    }
}

/// Eaten vs goals for a day.
struct DayProgress: Hashable, Sendable {
    var eaten: Nutrition
    var goals: DayGoals

    /// Negative when over. Format with `kcalText`, as Today's ring does.
    var kcalLeft: Double { goals.kcal - eaten.kcal }
    var proteinLeft: Double { goals.protein - eaten.protein }
    var carbsLeft: Double { goals.carbs - eaten.carbs }
    var fatLeft: Double { goals.fat - eaten.fat }
}
