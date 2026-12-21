import Foundation
import Observation
import SwiftData

/// The Coach conversation: you say what and where you ate, and it looks each food up in Tally's database, with the
/// same understanding Siri uses (`MealUnderstanding`, `MealResolver`). Nothing is logged until you add it.
@MainActor
@Observable
final class CoachModel {
    struct Message: Identifiable {
        enum Content {
            case said(String)
            case thinking
            case found(Lookup)
            /// Nothing matched; `query` opens Add Food searching for it.
            case notFound(query: String)
        }

        let id = UUID()
        var content: Content
    }

    /// The foods found for one message, editable until they're added.
    struct Lookup {
        struct Item: Identifiable {
            let id = UUID()
            var food: ResolvedFood
        }

        var items: [Item]
        var missing: [String]
        var meal: Meal
        var logged: DiaryActions.Logged?

        var kcal: Double { items.reduce(0) { $0 + $1.food.kcal } }
        var nutrition: Nutrition {
            items.reduce(.zero) { $0 + $1.food.food.nutrition(grams: $1.food.grams) }
        }

        /// What to know about where these came from. nil when they're all simply on the menu (or no place was said).
        var notes: [String] {
            var seen = Set<String>()
            return items.compactMap { item in
                switch item.food.origin {
                case .none, .menu: nil
                case .ingredient(let place):
                    "\(place)'s menu lists ingredients, so this counts only the ones you named."
                case .notOnMenu(let place):
                    "I couldn't find \(item.food.said?.name ?? item.food.name) on \(place)'s menu, so this is a typical one."
                case .noMenu(let place):
                    "I don't have a menu for \(place), so these are typical numbers."
                }
            }
            .filter { seen.insert($0).inserted }
        }
    }

    private(set) var messages: [Message] = []
    private(set) var isThinking = false
    private var work: Task<Void, Never>?

    /// Looks up what was said and answers with what it found.
    func send(_ text: String, context: ModelContext, now: Date = .now) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isThinking else { return }
        messages.append(Message(content: .said(text)))
        let reply = Message(content: .thinking)
        messages.append(reply)
        isThinking = true
        work = Task {
            let answer = await Self.answer(text, context: context, now: now)
            guard !Task.isCancelled else { return }
            if let i = messages.firstIndex(where: { $0.id == reply.id }) { messages[i].content = answer }
            isThinking = false
        }
    }

    /// A sentence the plain rules match clearly, food by food, is answered at once. Anything less goes to Apple
    /// Intelligence, which can take a few seconds.
    static func answer(_ text: String, context: ModelContext, now: Date,
                       understand: (String) async -> SpokenMeal = { await IntentEnvironment.understand($0) }) async -> Message.Content {
        var spoken = MealParser.parse(text)
        var result = await MealResolver.resolve(spoken, context: context, now: now)
        if result.found.isEmpty || !result.allClear {
            let understood = await understand(text)
            if understood != spoken {
                spoken = understood
                result = await MealResolver.resolve(spoken, context: context, now: now)
            }
        }
        guard !result.found.isEmpty else { return .notFound(query: spoken.items.first?.name ?? text) }
        return .found(Lookup(items: result.found.map { Lookup.Item(food: $0) }, missing: result.missing,
                             meal: spoken.meal ?? Meal.current(at: now)))
    }

    /// Starts over. What was added stays in the diary.
    func clear() {
        work?.cancel()
        messages = []
        isThinking = false
    }

    // MARK: Changing what was found

    func lookup(_ id: UUID) -> Lookup? {
        guard case .found(let lookup)? = messages.first(where: { $0.id == id })?.content else { return nil }
        return lookup
    }

    func update(_ id: UUID, _ change: (inout Lookup) -> Void) {
        guard let i = messages.firstIndex(where: { $0.id == id }), case .found(var lookup) = messages[i].content else { return }
        change(&lookup)
        messages[i].content = .found(lookup)
    }

    func setAmount(_ quantity: Double, _ portion: Portion, item: UUID, in id: UUID) {
        update(id) { lookup in
            guard let i = lookup.items.firstIndex(where: { $0.id == item }) else { return }
            lookup.items[i].food.quantity = quantity
            lookup.items[i].food.portion = portion
        }
    }

    func swap(_ item: Lookup.Item, to summary: FoodSummary, in id: UUID, context: ModelContext, now: Date = .now) async {
        guard let new = await MealResolver.swap(item.food, to: summary, context: context, now: now) else { return }
        update(id) { lookup in
            guard lookup.logged == nil, let i = lookup.items.firstIndex(where: { $0.id == item.id }) else { return }
            lookup.items[i].food = new
        }
    }

    // MARK: The diary

    /// Adds the foods to today as one log, so one undo removes them all.
    func add(_ id: UUID, actions: DiaryActions) {
        guard let lookup = lookup(id), lookup.logged == nil else { return }
        let items = lookup.items.map { (food: $0.food.food, quantity: $0.food.quantity, portion: $0.food.portion) }
        guard let logged = actions.logFoods(items, meal: lookup.meal) else { return }
        update(id) { $0.logged = logged }
    }

    func undo(_ id: UUID, actions: DiaryActions) {
        guard let logged = lookup(id)?.logged else { return }
        actions.undo(logged)
        update(id) { $0.logged = nil }
    }
}
