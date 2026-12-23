import AppIntents
import Foundation
import SwiftData

// Siri and Shortcuts actions. Each runs in the app's process and writes through `DiaryActions`, then answers with
// a short spoken line and a snippet. Phrases are in `TallyShortcuts`.

// MARK: Logging

struct LogFoodIntent: AppIntent {
    static let title: LocalizedStringResource = "Log Food"
    static let description = IntentDescription(
        "Logs a food to a meal in Tally. Without an amount it's what you had last time, or one serving.",
        categoryName: "Logging", searchKeywords: ["add", "eat", "ate", "food", "diary", "track"])

    @Parameter(title: "Food", requestValueDialog: "Which food?") var food: FoodEntity
    @Parameter(title: "Meal", description: "Leave empty for the meal at this time of day.") var meal: MealSlot?
    @Parameter(title: "Amount", description: "How many of the unit. Leave empty for last time's amount.")
    var quantity: Double?
    @Parameter(title: "Unit", description: "A portion such as \"1 cup\", \"slice\" or \"g\".") var unit: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Log \(\.$food) to \(\.$meal)") {
            \.$quantity
            \.$unit
        }
    }

    init() {}
    init(food: FoodEntity, meal: MealSlot? = nil) {
        self.food = food
        self.meal = meal
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetView {
        let actions = IntentEnvironment.ready()
        guard let detail = await FoodLibrary.detail(sourceID: food.id, context: actions.context) else {
            throw TallyIntentError.foodNotFound
        }
        let spokenUnit = unit.map { MealParser.units[$0.lowercased()] ?? $0.lowercased() }
        let last = FoodUsage.load(actions.context, now: actions.now()).last(food.id).map { ($0.quantity, $0.unitLabel) }
        let amount = SpokenAmount.resolve(detail, quantity: quantity, unit: spokenUnit, last: last)
        let logged = actions.log(detail, quantity: amount.quantity, portion: amount.portion,
                                 meal: meal.meal(at: actions.now(), calendar: actions.calendar))
        return try await answer(logged, actions)
    }
}

/// "I had two eggs, toast with butter and a coffee for breakfast": each food is matched to Tally's database
/// (Apple Intelligence or plain rules split the sentence; the numbers always come from Tally). Clear foods are
/// logged right away; when one is a guess or missing, what was found is shown first to confirm.
struct DescribeMealIntent: AppIntent {
    static let supportedModes: IntentModes = [.background, .foreground(.dynamic)]
    static let title: LocalizedStringResource = "Log What I Ate"
    static let description = IntentDescription(
        "Logs what you ate or drank to today's food diary: one food or several, like \"two eggs, toast with butter and a coffee for breakfast\". Tally finds each in its food database and works out the calories, with the amount you said or last time's. Say where it's from (\"a Big Mac and medium fries from McDonald's\") and it's looked up on that menu. Any restaurant works, not only chains: Tally finds it in Maps, reads the menu on its website and estimates the dish. For calories with no food, use Quick Add Calories; for a meal you've saved by name, Log Saved Meal.",
        categoryName: "Logging", searchKeywords: ["ate", "had", "eat", "food", "meal", "log", "track", "diary", "drink", "restaurant"])

    @Parameter(title: "What you had",
               description: "Every food and drink, each with its amount when one was said, in the person's own words, such as \"5 eggs and 2 slices of toast\". Include the restaurant or store when one was said, such as \"a chicken bowl from Chipotle\". Nothing they didn't say, and no calories.",
               requestValueDialog: "What did you have?") var text: String
    @Parameter(title: "Meal", description: "The meal named, if any. Leave empty for the one at this time of day.")
    var meal: MealSlot?

    static var parameterSummary: some ParameterSummary { Summary("Log \(\.$text) to \(\.$meal)") }

    init() {}
    init(text: String, meal: MealSlot? = nil) {
        self.text = text
        self.meal = meal
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetView {
        let actions = IntentEnvironment.ready()
        if let place = MealParser.parse(text).items.compactMap(\.place).first(where: { !$0.isChain }) {
            Task { _ = await IntentEnvironment.visitRestaurant(place.name) }
        }
        let words = text
        let understanding = Task { await IntentEnvironment.understand(words) }
        let rules = MealParser.parse(text)
        let spoken: SpokenMeal
        if await RestaurantLookup.knows(rules, limit: .seconds(10)) {
            understanding.cancel()
            spoken = rules
        } else {
            spoken = await understanding.value
        }
        let matched = await MealResolver.resolve(spoken, context: actions.context, now: actions.now())
        // Siri gives up on an action that takes too long.
        let result = await RestaurantLookup.fill(matched, spoken: spoken, limit: .seconds(15))
        guard !result.found.isEmpty else {
            // Nothing matched: open Add Food searching for what was said, to pick or create it there.
            guard IntentEnvironment.canOpenApp else { throw TallyIntentError.notUnderstood(text) }
            let query = spoken.items.first?.name ?? text
            AppRoute.request(.search, meal: meal?.meal ?? spoken.meal, query: query)
            try await continueInForeground("I couldn't find \(query). Opening Tally to search for it.",
                                           alwaysConfirm: false)
            throw TallyIntentError.notUnderstood(text)
        }
        let target = meal?.meal ?? spoken.meal ?? actions.currentMeal
        // Undo is one tap away, so it only asks when a food is a guess or wasn't found.
        if !result.allClear, IntentEnvironment.confirms {
            try await requestConfirmation(
                result: .result(dialog: "\(IntentSpeech.confirm(result, meal: target))",
                                view: MealPreviewSnippet(foods: result.found, missing: result.missing, meal: target)),
                confirmationActionName: .add)
        }
        let items = result.found.map { (food: $0.food, quantity: $0.quantity, portion: $0.portion) }
        guard let logged = actions.logFoods(items, meal: target) else { throw TallyIntentError.notUnderstood(text) }
        return try await answer(logged, actions)
    }
}

/// "Log 5 eggs into Tally", all in one sentence. The amount and food come as one value (`SpokenFoodEntity`).
struct LogSpokenFoodIntent: AppIntent {
    static let title: LocalizedStringResource = "Log an Amount of Food"
    static let description = IntentDescription("Logs an amount and a food said together, like \"5 eggs\".",
                                               categoryName: "Logging", searchKeywords: ["add", "eat", "ate", "food", "track"])

    @Parameter(title: "Food", requestValueDialog: "What did you have?") var food: SpokenFoodEntity
    @Parameter(title: "Meal", description: "Leave empty for the meal at this time of day.") var meal: MealSlot?

    static var parameterSummary: some ParameterSummary { Summary("Log \(\.$food) to \(\.$meal)") }

    init() {}
    init(food: SpokenFoodEntity, meal: MealSlot? = nil) {
        self.food = food
        self.meal = meal
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetView {
        let actions = IntentEnvironment.ready()
        let spoken = MealParser.parse(food.text)
        let target = meal?.meal ?? spoken.meal ?? actions.currentMeal
        var items: [(food: FoodDetail, quantity: Double, portion: Portion)] = []
        if let id = food.sourceID, let item = spoken.items.first,
           let detail = await FoodLibrary.detail(sourceID: id, context: actions.context) {
            let last = FoodUsage.load(actions.context, now: actions.now()).last(id).map { ($0.quantity, $0.unitLabel) }
            let amount = SpokenAmount.resolve(detail, quantity: item.quantity, unit: item.unit, last: last)
            items = [(detail, amount.quantity, amount.portion)]
        } else {
            let result = await MealResolver.resolve(spoken, context: actions.context, now: actions.now())
            guard !result.found.isEmpty else { throw TallyIntentError.notUnderstood(food.text) }
            if !result.allClear, IntentEnvironment.confirms {
                try await requestConfirmation(
                    result: .result(dialog: "\(IntentSpeech.confirm(result, meal: target))",
                                    view: MealPreviewSnippet(foods: result.found, missing: result.missing, meal: target)),
                    confirmationActionName: .add)
            }
            items = result.found.map { ($0.food, $0.quantity, $0.portion) }
        }
        guard let logged = actions.logFoods(items, meal: target) else { throw TallyIntentError.notUnderstood(food.text) }
        return try await answer(logged, actions)
    }
}

struct LogSavedMealIntent: AppIntent {
    static let title: LocalizedStringResource = "Log Saved Meal"
    static let description = IntentDescription("Logs every food of one of the meals you've saved in Tally, such as your usual breakfast, to today.",
                                               categoryName: "Logging", searchKeywords: ["usual", "meal", "add"])

    @Parameter(title: "Saved meal", description: "One of the meals saved in Tally, by its name.", requestValueDialog: "Which saved meal?") var savedMeal: SavedMealEntity
    @Parameter(title: "Meal", description: "Leave empty for the meal at this time of day.") var meal: MealSlot?

    static var parameterSummary: some ParameterSummary { Summary("Log \(\.$savedMeal) to \(\.$meal)") }

    init() {}
    init(savedMeal: SavedMealEntity, meal: MealSlot? = nil) {
        self.savedMeal = savedMeal
        self.meal = meal
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetView {
        let actions = IntentEnvironment.ready()
        guard let saved = SavedMealLookup.find(savedMeal.id, context: actions.context),
              let logged = actions.logSavedMeal(saved, meal: meal.meal(at: actions.now(), calendar: actions.calendar))
        else { throw TallyIntentError.foodNotFound }
        return try await answer(logged, actions)
    }
}

struct QuickAddIntent: AppIntent {
    static let title: LocalizedStringResource = "Quick Add Calories"
    static let description = IntentDescription(
        "Adds a number of calories to today, and optionally protein, carbs and fat, with no food behind them. Only for when you say how many calories; to log a food, use Log What I Ate.",
        categoryName: "Logging", searchKeywords: ["calories", "kcal", "macros", "quick"])

    @Parameter(title: "Calories", description: "The number of calories said. Never an estimate.", inclusiveRange: (0, 10_000),
               requestValueDialog: "How many calories?") var calories: Double
    @Parameter(title: "Meal", description: "Leave empty for the meal at this time of day.") var meal: MealSlot?
    @Parameter(title: "Protein (g)", description: "Grams of protein, only when said.") var protein: Double?
    @Parameter(title: "Carbs (g)", description: "Grams of carbs, only when said.") var carbs: Double?
    @Parameter(title: "Fat (g)", description: "Grams of fat, only when said.") var fat: Double?
    @Parameter(title: "Name", description: "What to call it in the diary, such as Office party. Leave empty when nothing was said.") var name: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Add \(\.$calories) calories to \(\.$meal)") {
            \.$protein
            \.$carbs
            \.$fat
            \.$name
        }
    }

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetView {
        let actions = IntentEnvironment.ready()
        let n = Nutrition(kcal: calories, protein: protein ?? 0, carbs: carbs ?? 0, fat: fat ?? 0)
        guard let logged = actions.quickAdd(n, name: name, meal: meal.meal(at: actions.now(), calendar: actions.calendar))
        else { throw TallyIntentError.nothingToAdd }
        return try await answer(logged, actions)
    }
}

struct CopyMealIntent: AppIntent {
    static let title: LocalizedStringResource = "Copy a Meal"
    static let description = IntentDescription(
        "Logs everything from a meal on another day again, today, such as yesterday's lunch.",
        categoryName: "Logging", searchKeywords: ["again", "repeat", "same", "yesterday", "copy"])

    @Parameter(title: "Meal", description: "The meal to log again, such as lunch.", requestValueDialog: "Which meal?") var meal: MealSlot
    @Parameter(title: "From", description: "The day to copy the meal from. Leave empty for yesterday.") var day: Date?
    @Parameter(title: "To", description: "Today's meal to add it to. Leave empty for the same meal.") var target: MealSlot?

    static var parameterSummary: some ParameterSummary {
        Summary("Copy \(\.$meal) from \(\.$day)") { \.$target }
    }

    init() {}
    init(meal: MealSlot) { self.meal = meal }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetView {
        let actions = IntentEnvironment.ready()
        let source = day.map { actions.calendar.startOfDay(for: $0) }
            ?? actions.calendar.date(byAdding: .day, value: -1, to: actions.today)!
        guard let logged = actions.copyMeal(meal.meal, from: source, to: target?.meal) else {
            throw TallyIntentError.nothingToCopy(DiaryActions.copyName(meal.meal, from: source, now: actions.now(),
                                                                       calendar: actions.calendar).lowercased())
        }
        return try await answer(logged, actions)
    }
}

struct LogWeightIntent: AppIntent {
    static let title: LocalizedStringResource = "Log Weight"
    static let description = IntentDescription("Saves a weigh-in in Tally and Apple Health.",
                                               categoryName: "Body", searchKeywords: ["weigh", "weight", "scale"])

    @Parameter(title: "Weight", description: "Body weight with its unit, such as 182.4 pounds.", requestValueDialog: "What do you weigh?") var weight: Measurement<UnitMass>

    static var parameterSummary: some ParameterSummary { Summary("Log weight of \(\.$weight)") }

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let actions = IntentEnvironment.ready()
        let kg = weight.converted(to: .kilograms).value
        guard let entry = actions.logWeight(kg: kg) else { throw TallyIntentError.badWeight }
        await IntentEnvironment.saveWeightToHealth(entry)
        await IntentEnvironment.afterWrite(actions)
        return .result(dialog: "\(IntentSpeech.weightLogged(kg))")
    }
}

struct UndoLastLogIntent: AppIntent {
    static let title: LocalizedStringResource = "Undo Last Log"
    static let description = IntentDescription(
        "Takes back the last food or meal logged in Tally from Siri, Shortcuts, a widget, a notification or a one-tap log.",
        categoryName: "Logging", searchKeywords: ["undo", "remove", "delete", "oops"])

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let actions = IntentEnvironment.ready()
        guard let undone = actions.undoLast() else { throw TallyIntentError.nothingToUndo }
        await IntentEnvironment.afterWrite(actions)
        return .result(dialog: "\(IntentSpeech.undone(undone))")
    }
}

/// The Undo button in a logging snippet: removes exactly what that log added.
struct UndoLogIntent: AppIntent {
    static let title: LocalizedStringResource = "Undo Log"
    static let isDiscoverable = false

    @Parameter(title: "Entries") var entryIDs: String
    @Parameter(title: "Name") var name: String
    @Parameter(title: "Meal") var meal: MealSlot

    init() {}
    init(_ logged: DiaryActions.Logged) {
        entryIDs = logged.entryIDs.map(\.uuidString).joined(separator: ",")
        name = logged.name
        meal = MealSlot(logged.meal)
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let actions = IntentEnvironment.ready()
        let ids = entryIDs.split(separator: ",").compactMap { UUID(uuidString: String($0)) }
        let logged = DiaryActions.Logged(entryIDs: ids, name: name, meal: meal.meal, kcal: 0, date: actions.now())
        guard actions.undo(logged) > 0 else { throw TallyIntentError.nothingToUndo }
        await IntentEnvironment.afterWrite(actions)
        return .result(dialog: "\(IntentSpeech.undone(logged))")
    }
}

// MARK: Reading

/// "How much protein is in this?" about the food on screen, or any food.
struct FoodNutritionIntent: AppIntent {
    static let title: LocalizedStringResource = "Food Nutrition"
    static let description = IntentDescription(
        "Says the calories, protein, carbs and fat in a serving of a food you log in Tally or have open there. It doesn't log anything.",
        categoryName: "Foods", searchKeywords: ["protein", "calories", "carbs", "fat", "macros", "nutrition", "how much"])

    @Parameter(title: "Food", description: "The food asked about, or the one open in Tally.", requestValueDialog: "Which food?") var food: FoodEntity

    static var parameterSummary: some ParameterSummary { Summary("Nutrition of \(\.$food)") }

    init() {}
    init(food: FoodEntity) { self.food = food }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<FoodEntity> & ProvidesDialog {
        .result(value: food, dialog: "\(IntentSpeech.nutrition(food))")
    }
}

struct CaloriesLeftIntent: AppIntent {
    static let title: LocalizedStringResource = "Calories Left Today"
    static let description = IntentDescription("Says how many calories and how much protein are left of today's goals in Tally.",
                                               categoryName: "Today", searchKeywords: ["remaining", "left", "budget", "macros"])

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Int> & ProvidesDialog & ShowsSnippetView {
        let actions = IntentEnvironment.ready()
        let progress = await IntentEnvironment.progress(actions)
        return .result(value: Int(progress.kcalLeft.rounded()), dialog: "\(IntentSpeech.left(progress))",
                       view: LeftSnippet(progress: progress))
    }
}

struct DaySummaryIntent: AppIntent {
    static let title: LocalizedStringResource = "Today's Summary"
    static let description = IntentDescription("Says what you've eaten today, by meal, and your protein against its goal.",
                                               categoryName: "Today", searchKeywords: ["eaten", "today", "summary", "total"])

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetView {
        let actions = IntentEnvironment.ready()
        let progress = await IntentEnvironment.progress(actions)
        let meals = IntentSpeech.mealTotals(actions)
        return .result(dialog: "\(IntentSpeech.summary(meals, progress))",
                       view: DaySnippet(meals: meals, progress: progress))
    }
}

// MARK: Shared

/// After a log: catch up widgets and notifications, then say what was added with an Undo snippet.
@MainActor
private func answer(_ logged: DiaryActions.Logged, _ actions: DiaryActions) async throws
    -> some IntentResult & ProvidesDialog & ShowsSnippetView {
    await IntentEnvironment.afterWrite(actions)
    let progress = await IntentEnvironment.progress(actions)
    return .result(dialog: "\(IntentSpeech.logged(logged, progress))",
                   view: LoggedSnippet(logged: logged, progress: progress))
}

/// What Siri says. Kept apart from the intents so it's tested on its own.
@MainActor
enum IntentSpeech {
    /// "Added Banana to breakfast, 105 calories. 1,240 left."
    static func logged(_ logged: DiaryActions.Logged, _ progress: DayProgress) -> String {
        let meal = logged.meal == .snacks ? "snacks" : logged.meal.rawValue
        let kcal = Nutrition.labelKcal(logged.kcal)
        let left = progress.kcalLeft < 0 ? "\(abs(progress.kcalLeft).kcalText) over today."
                                         : "\(progress.kcalLeft.kcalText) left."
        return "Added \(logged.name) to \(meal), \(kcal.kcalText) \(kcal == 1 ? "calorie" : "calories"). \(left)"
    }

    /// "You have 650 calories and 40 grams of protein left." / "You're 120 calories over today."
    static func left(_ p: DayProgress) -> String {
        if p.kcalLeft < 0 { return "You're \(abs(p.kcalLeft).kcalText) calories over today." }
        let protein = Int(p.proteinLeft.rounded())
        guard protein > 0 else { return "You have \(p.kcalLeft.kcalText) calories left, and you've hit your protein." }
        return "You have \(p.kcalLeft.kcalText) calories and \(protein) grams of protein left."
    }

    /// "650 kcal left" / "120 kcal over"
    static func kcalLeftShort(_ p: DayProgress) -> String {
        "\(abs(p.kcalLeft).kcalText) kcal \(p.kcalLeft < 0 ? "over" : "left")"
    }

    static func mealTotals(_ actions: DiaryActions) -> [(meal: Meal, kcal: Double)] {
        let entries = (try? actions.context.fetch(LogEntry.day(actions.today, calendar: actions.calendar))) ?? []
        return Meal.allCases.map { meal in
            (meal, entries.filter { $0.meal == meal }.reduce(0) { $0 + $1.nutrition.kcal })
        }
    }

    /// "So far today: 1,420 calories. Breakfast 400, lunch 620 and snacks 400. 96 of 150 grams of protein."
    static func summary(_ meals: [(meal: Meal, kcal: Double)], _ p: DayProgress) -> String {
        let eaten = meals.filter { $0.kcal > 0 }
        guard !eaten.isEmpty else { return "You haven't logged anything today." }
        let parts = eaten.enumerated().map { i, row in
            let name = row.meal == .snacks ? "snacks" : row.meal.rawValue
            return "\(i == 0 ? name.capitalized : name) \(row.kcal.kcalText)"
        }
        let list = parts.count == 1 ? parts[0]
            : parts.dropLast().joined(separator: ", ") + " and " + parts.last!
        let total = eaten.reduce(0) { $0 + $1.kcal }
        return "So far today: \(total.kcalText) calories. \(list). "
            + "\(Int(p.eaten.protein.rounded())) of \(Int(p.goals.protein.rounded())) grams of protein."
    }

    /// "Log 2 × 1 large Egg and 1 slice Toast to breakfast? 230 calories. I couldn't find unicorn."
    static func confirm(_ r: MealResolver.Result, meal: Meal) -> String {
        let list = r.found.map { "\($0.amount) \($0.name)" }
        let joined = list.count == 1 ? list[0] : list.dropLast().joined(separator: ", ") + " and " + list.last!
        let kcal = Nutrition.labelKcal(r.found.reduce(0) { $0 + $1.kcal })
        var text = "Log \(joined) to \(meal == .snacks ? "snacks" : meal.rawValue)? \(kcal.kcalText) calories."
        if !r.missing.isEmpty { text += " I couldn't find \(r.missing.joined(separator: " or "))." }
        for food in r.found {
            if !food.leftIn.isEmpty { text += " The \(food.name) still counts the \(food.leftIn.joined(separator: " and "))." }
            if case .notOnMenu(let place) = food.origin { text += " The \(food.name) is a typical one, not \(place)'s." }
            if case .noMenu(let place) = food.origin { text += " I don't have a menu for \(place), so the \(food.name) is a typical one." }
            if case .estimated(let source) = food.origin {
                let range = source.estimate.range
                let from = source.menu == nil ? "" : " from \(source.restaurant)'s menu"
                text += " The \(food.name)\(from) is an estimate, probably \(range.lowerBound.kcalText) to \(range.upperBound.kcalText)."
            }
        }
        return text
    }

    /// "Banana, 1 medium: 110 calories, 1.3 grams of protein, 27 grams of carbs and 0.4 grams of fat."
    static func nutrition(_ f: FoodEntity) -> String {
        func g(_ v: Double) -> String { v.formatted(.number.precision(.fractionLength(0...1))) }
        return "\(f.name), \(f.serving): \(f.calories) calories, \(g(f.protein)) grams of protein, "
            + "\(g(f.carbs)) grams of carbs and \(g(f.fat)) grams of fat."
    }

    /// "Logged 182.4 lb."
    static func weightLogged(_ kg: Double) -> String { "Logged \(BodyUnit.text(kg))." }

    /// "Removed Banana from breakfast."
    static func undone(_ logged: DiaryActions.Logged) -> String {
        "Removed \(logged.name) from \(logged.meal == .snacks ? "snacks" : logged.meal.rawValue)."
    }
}
