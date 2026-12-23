import CoreGraphics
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
            /// A photo of the meal, with what was said about it.
            case photo(CGImage, String)
            case looking
            /// Looking it up, at this restaurant's website when it isn't one of Tally's.
            case thinking(place: String?)
            case found(Lookup)
            /// Nothing matched; `query` opens Add Food searching for it.
            case notFound(query: String, said: [SpokenItem])
            /// Something isn't clear, so it asks.
            case asking(String)
        }

        let id = UUID()
        var content: Content
    }

    /// How much of a food in a photo there was, next to a usual serving. A photo can't show that, so it's tapped.
    enum Size: Double, CaseIterable, Identifiable {
        case bite = 0.25, half = 0.5, normal = 1, large = 1.5, double = 2, triple = 3
        var id: Double { rawValue }
        var label: String {
            switch self {
            case .bite: "Bite"
            case .half: "½"
            case .normal: "Normal"
            case .large: "1½×"
            case .double: "2×"
            case .triple: "3×"
            }
        }
        var spoken: String {
            switch self {
            case .bite: "A bite"
            case .half: "Half a serving"
            case .normal: "A normal serving"
            case .large: "One and a half servings"
            case .double: "Two servings"
            case .triple: "Three servings"
            }
        }
    }

    /// The foods found for one message, editable until they're added.
    struct Lookup {
        struct Item: Identifiable {
            let id = UUID()
            var food: ResolvedFood
            /// For a food in a photo whose amount wasn't said.
            var sizing: Sizing?
            /// Being looked up again, under another name.
            var isChanging = false

            struct Sizing: Equatable {
                var usual: Double
                var portion: Portion
                /// nil until it's tapped.
                var size: Size?
            }

            init(food: ResolvedFood, inPhoto: Bool = false, size: Size? = nil) {
                self.food = food
                guard inPhoto, food.said?.quantity == nil else { return }
                // A usual serving, not last time's amount: that could have been a triple.
                let usual = SpokenAmount.resolve(food.food, quantity: nil, unit: food.said?.unit)
                // A restaurant serves its own size.
                let served = switch food.origin {
                case .menu, .published, .estimated: true
                default: false
                }
                sizing = Sizing(usual: usual.quantity, portion: usual.portion)
                resize(size ?? (served ? .normal : nil))
            }

            mutating func resize(_ size: Size?) {
                guard let sizing else { return }
                self.sizing?.size = size
                food.quantity = sizing.usual * (size ?? .normal).rawValue
                food.portion = sizing.portion
            }

            var needsSize: Bool { sizing != nil && sizing?.size == nil }

            /// The food as it was said, to correct it by.
            var spoken: SpokenItem { food.said ?? SpokenItem(name: food.name) }
        }

        var items: [Item]
        /// Foods said that weren't found.
        var unresolved: [SpokenItem] = []
        /// Its foods came from a photo.
        var isPhoto = false
        /// Seen in the photo, but not among the foods they named.
        var alsoSeen: [String] = []
        var place: SpokenPlace?
        /// Every amount is known, so it can be added.
        var isReady: Bool { !items.contains { $0.needsSize || $0.isChanging } }
        var missing: [String] { unresolved.map(\.name) }
        var meal: Meal
        /// The answer this one corrects or adds to.
        var replaces: UUID?
        /// A later answer took over.
        var isReplaced = false
        var logged: DiaryActions.Logged?

        var kcal: Double { items.reduce(0) { $0 + $1.food.kcal } }
        var nutrition: Nutrition {
            items.reduce(.zero) { $0 + $1.food.food.nutrition(grams: $1.food.grams) }
        }

        /// What to know about where these came from. nil when they're all simply on the menu (or no place was said).
        var notes: [String] {
            var seen = Set<String>()
            let counted = items.compactMap { item in
                item.food.leftIn.isEmpty ? nil : "I couldn't take the \(item.food.leftIn.joined(separator: " and ")) off \(item.food.name), so this may still count it."
            }
            return counted + [picks].compactMap { $0 } + items.compactMap { item in
                switch item.food.origin {
                // An estimate explains itself where it's shown.
                case .none, .menu, .estimated, .published: nil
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

        /// "Toast and meat aren't counted": what you pick with a dish, when you didn't say which.
        private var picks: String? {
            guard !openChoices.isEmpty else { return nil }
            return "Did you have \(openChoices.map(\.what).formatted(.list(type: .or)))? Tell me which and I'll add it."
        }

        /// What's picked with a dish here that wasn't said.
        var openChoices: [NutritionTable.Choice] {
            let names = items.map(\.food.name)
            var left: [NutritionTable.Choice] = []
            for item in items {
                guard case .published(let source) = item.food.origin else { continue }
                for choice in source.choices where !left.contains(where: { $0.what == choice.what }) {
                    let said = ([choice.what] + choice.options).contains { option in names.contains { MealFollowUp.isSame($0, option) } }
                    if !said { left.append(choice) }
                }
            }
            return left
        }
    }

    /// The restaurants outside Tally's database that a sentence names, to say what's being looked up.
    static func unknownPlace(in text: String) -> String? {
        MealParser.parse(text).items.compactMap(\.place).first { !$0.isChain }?.name.capitalized
    }

    private(set) var messages: [Message] = []
    private(set) var isThinking = false
    private var work: Task<Void, Never>?

    /// Looks up what was said and answers with what it found. "That's wrong, it's …" changes the answer before it.
    func send(_ text: String, context: ModelContext, now: Date = .now) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isThinking else { return }
        let previous = previous
        messages.append(Message(content: .said(text)))
        let reply = Message(content: .thinking(place: Self.unknownPlace(in: text)))
        messages.append(reply)
        isThinking = true
        work = Task {
            let answer = await Self.answer(text, after: previous, context: context, now: now, read: IntentEnvironment.read,
                                           // The reader is the model; past it, the plain rules.
                                           understand: { MealParser.parse($0) })
            guard !Task.isCancelled else { return }
            if let i = messages.firstIndex(where: { $0.id == reply.id }) { messages[i].content = answer }
            // The corrected answer takes over from the one before it.
            if case .found(let lookup) = answer, let old = lookup.replaces { update(old) { $0.isReplaced = true } }
            isThinking = false
        }
    }

    /// Names the foods in the photo and looks them up, with what was said about it: "from Nation's, no hashbrowns".
    func send(_ photo: CGImage, _ text: String, context: ModelContext, now: Date = .now) {
        guard !isThinking else { return }
        messages.append(Message(content: .photo(photo, text)))
        let reply = Message(content: .looking)
        messages.append(reply)
        isThinking = true
        work = Task {
            let answer = await Self.answer(photo, said: text, context: context, now: now,
                                           see: IntentEnvironment.see, read: IntentEnvironment.read)
            guard !Task.isCancelled else { return }
            if let i = messages.firstIndex(where: { $0.id == reply.id }) { messages[i].content = answer }
            isThinking = false
        }
    }

    static func answer(_ photo: CGImage, said text: String, context: ModelContext, now: Date,
                       see: @MainActor (CGImage) async -> [String]?,
                       read: @MainActor (String, [MealReading.Food]) async -> MealReading?) async -> Message.Content {
        let parts = PlaceParser.segments(" " + MealParser.normalize(text))
        let place = parts.compactMap(\.place).first
        // The restaurant's website takes the longest, so it's opened while the photo is looked at.
        if let place, !place.isChain { Task { _ = await IntentEnvironment.visitRestaurant(place.name) } }
        let hasWords = !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let names = await see(photo)
        guard let names, !names.isEmpty else {
            // What was said still counts.
            if hasWords, !MealParser.parse(text).items.isEmpty { return await answer(text, context: context, now: now, read: read, understand: { MealParser.parse($0) }) }
            return .asking(names == nil ? "I couldn't make out that photo. What did you have?" : "I don't see any food in that photo. What did you have?")
        }
        let seen = names.map { SpokenItem(name: $0, place: place) }
        let meal = MealParser.parse(text).meal
        var foods = seen
        // What was said besides where it's from.
        let rest = parts.map(\.text).joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: " ,."))
        if hasWords, !MealParser.parse(rest).items.isEmpty || MealFollowUp.read(rest) != .new(rest) {
            foods = await adjusted(seen, by: text, rest: rest, place: place, read: read)
        }
        // Foods they named beat the photo's guesses, which are offered instead.
        let also = seen.filter { food in !foods.contains(food) && !foods.contains { MealFollowUp.isSame($0.name, food.name) } }
        let isNamed = !foods.contains(where: seen.contains)
        guard !foods.isEmpty else { return .asking("That was everything. What did you have?") }
        foods = await searchable(foods)
        let answer = await resolve(SpokenMeal(groups: foods.map { [$0] }, meal: meal), nil, context, now, said: text, isPhoto: true)
        guard case .found(var lookup) = answer else { return answer }
        lookup.place = place
        if isNamed { lookup.alsoSeen = also.map(\.name) }
        return .found(lookup)
    }

    /// A restaurant's menu is searched for what was seen; the food database needs a plainer name.
    private static func searchable(_ foods: [SpokenItem]) async -> [SpokenItem] {
        var foods = foods
        for i in foods.indices where foods[i].place == nil { foods[i].name = await PhotoReading.searchName(foods[i].name) }
        return foods
    }

    /// The foods in the photo, changed by what was said.
    private static func adjusted(_ seen: [SpokenItem], by text: String, rest: String, place: SpokenPlace?,
                                 read: @MainActor (String, [MealReading.Food]) async -> MealReading?) async -> [SpokenItem] {
        // "No hashbrowns" and "also a coffee" need no model.
        switch MealFollowUp.read(rest) {
        case .remove(let names):
            var foods = seen
            for name in names {
                if foods.contains(where: { MealFollowUp.isSame($0.name, name) }) { foods.removeAll { MealFollowUp.isSame($0.name, name) } }
            }
            return foods
        case .add(let words):
            return seen + MealParser.parse(words).items.map { var item = $0; item.place = item.place ?? place; return item }
        default: break
        }
        if let reading = await read(text, seen.map(\.reading)) {
            guard reading.kind != .question else { return seen }
            return reading.applied(to: seen.map(\.reading)).map { entry in
                if let from = entry.from, !entry.isChanged { return seen[from] }
                return SpokenItem(entry, was: entry.from.map { seen[$0] })
            }
        }
        let said = MealParser.parse(text).items
        return said.isEmpty ? seen : said
    }

    /// The last answer, for a message that changes it.
    struct Previous {
        var id: UUID
        var items: [Lookup.Item] = []
        /// What was said that wasn't found.
        var missing: [SpokenItem] = []
        var meal: Meal?
        var isLogged = false
        var isPhoto = false
        /// What the answer asked about: "toast or meat?"
        var choices: [NutritionTable.Choice] = []

        /// "Wheat toast and bacon" answers that; "a burger" doesn't.
        func isAsked(_ text: String) -> Bool {
            let items = MealParser.parse(text).items
            let options = choices.flatMap { [$0.what] + $0.options }
            return !items.isEmpty && items.allSatisfy { item in
                item.place == nil && options.contains { MealFollowUp.isSame($0, item.name) }
            }
        }

        var foods: [SpokenItem] { items.map(\.spoken) + missing }
    }

    private var previous: Previous? {
        for message in messages.reversed() {
            switch message.content {
            case .found(let lookup):
                return Previous(id: message.id, items: lookup.items, missing: lookup.unresolved, meal: lookup.meal, isLogged: lookup.logged != nil,
                                isPhoto: lookup.isPhoto,
                                choices: lookup.openChoices)
            case .notFound(_, let said): return Previous(id: message.id, missing: said)
            case .said, .photo, .looking, .thinking, .asking: continue
            }
        }
        return nil
    }

    static func answer(_ text: String, after previous: Previous? = nil, context: ModelContext, now: Date,
                       read: @MainActor (String, [MealReading.Food]) async -> MealReading? = { _, _ in nil },
                       understand: @escaping @MainActor (String) async -> SpokenMeal = { await IntentEnvironment.understand($0) }) async -> Message.Content {
        // The restaurant's website takes the longest, so it's opened while the message is still being read.
        if let place = MealParser.parse(text).items.compactMap(\.place).first(where: { !$0.isChain }) {
            Task { _ = await IntentEnvironment.visitRestaurant(place.name) }
        }
        // A plain "Big Mac and fries at McDonald's" needs no model.
        if previous == nil, !text.contains("?") {
            let spoken = MealParser.parse(text)
            let result = await MealResolver.resolve(spoken, context: context, now: now)
            if !result.found.isEmpty, result.allClear { return await resolve(spoken, nil, context, now) }
        }
        let foods = previous?.foods ?? []
        if let reading = await read(text, foods.map(\.reading)) {
            return await answer(text, reading, previous, context, now)
        }
        var followUp = MealFollowUp.read(text)
        if case .new = followUp, previous?.isAsked(text) == true { followUp = .add(text) }
        guard let previous, !previous.foods.isEmpty else {
            switch followUp {
            case .new, .remove: return await answer(text, nil, context, now, understand) { $0 }
            case .replace(let words), .add(let words): return await answer(words, nil, context, now, understand) { $0 }
            case .complaint: return .asking("What did you have?")
            }
        }
        switch followUp {
        case .new:
            return await answer(text, nil, context, now, understand) { $0 }
        case .complaint:
            return .asking("Sorry about that. What should it be?")
        case .add(let words):
            // Once it's in the diary, more food is an entry of its own.
            guard !previous.isLogged else { return await answer(words, nil, context, now, understand) { $0 } }
            let place = previous.foods.first?.place
            return await answer(words, previous, context, now, understand) { meal in
                Self.mapped(meal) { item in if item.place == nil { item.place = place } }
            }
        case .replace(let words):
            var kept = previous
            // "It was from Denny's": the same foods, somewhere else.
            let said = MealParser.parse(words)
            if said.items.isEmpty, let place = PlaceParser.segments(" " + MealParser.normalize(words)).compactMap(\.place).first {
                kept.items = []
                kept.missing = []
                let foods = previous.foods.map { food in
                    var food = food
                    food.place = place
                    return food
                }
                return await resolve(SpokenMeal(groups: foods.map { [$0] }, meal: previous.meal), kept, context, now)
            }
            let foods = previous.foods
            func target(_ item: SpokenItem) -> SpokenItem? {
                foods.first { MealFollowUp.isSame($0.name, item.name) } ?? (said.items.count == 1 ? foods.first : nil)
            }
            let targets = said.items.compactMap(target)
            kept.items.removeAll { targets.contains($0.spoken) }
            kept.missing.removeAll { targets.contains($0) }
            return await answer(words, kept, context, now, understand) { meal in
                Self.mapped(meal) { item in
                    guard let old = target(item) else { return }
                    if item.place == nil { item.place = old.place }
                    if item.without.isEmpty { item.without = old.without }
                }
            }
        case .remove(let names):
            var kept = previous
            var changed: [SpokenItem] = []
            for name in names {
                if let food = kept.foods.first(where: { MealFollowUp.isSame($0.name, name) }) {
                    kept.items.removeAll { $0.spoken == food }
                    kept.missing.removeAll { $0 == food }
                } else if var food = changed.first ?? kept.foods.first {
                    // Not a food of its own, so it came with the main one.
                    kept.items.removeAll { $0.spoken == food }
                    kept.missing.removeAll { $0 == food }
                    changed.removeAll { $0 == food }
                    food.without.append(name)
                    changed.append(food)
                }
            }
            guard !changed.isEmpty || !kept.foods.isEmpty else { return .asking("That was everything. What did you have?") }
            return await resolve(SpokenMeal(groups: changed.map { [$0] }, meal: previous.meal), kept, context, now)
        }
    }

    /// Does what the model read in the message: changes the meal, starts another, or answers.
    private static func answer(_ text: String, _ reading: MealReading, _ previous: Previous?, _ context: ModelContext, _ now: Date) async -> Message.Content {
        guard reading.kind != .question else {
            return .asking(await IntentEnvironment.reply(text, await facts(previous, context, now)))
        }
        let before = previous?.foods ?? []
        let entries = reading.applied(to: before.map(\.reading))
        if reading.kind == .change, entries.count == before.count, !entries.contains(where: \.isChanged) {
            return .asking("Sorry about that. What should it be?")
        }
        guard !entries.isEmpty else {
            return .asking(before.isEmpty ? "What did you have, and where from?" : "That was everything. What did you have?")
        }
        let meal = MealParser.parse(text).meal
        // Once it's in the diary, more food is an entry of its own.
        let onlyMore = previous?.isLogged == true && entries.filter { $0.from != nil && !$0.isChanged }.count == before.count
        let isNew = reading.kind == .newMeal || onlyMore
        let changed = entries.filter { $0.isChanged || isNew && $0.from == nil }.map { SpokenItem($0, was: $0.from.map { before[$0] }) }
        guard !isNew, var kept = previous else {
            return await resolve(SpokenMeal(groups: changed.map { [$0] }, meal: meal), nil, context, now, said: text)
        }
        let same = entries.filter { !$0.isChanged }.compactMap { $0.from.map { before[$0] } }
        kept.items.removeAll { !same.contains($0.spoken) }
        kept.missing.removeAll { !same.contains($0) }
        // In the order they were in, not with the corrected one first.
        let order = entries.map { entry in entry.isChanged ? SpokenItem(entry, was: entry.from.map { before[$0] }) : before[entry.from!] }
        return await resolve(SpokenMeal(groups: changed.map { [$0] }, meal: meal ?? previous?.meal), kept, context, now, said: text, order: order)
    }

    /// Tally's numbers for a question.
    private static func facts(_ previous: Previous?, _ context: ModelContext, _ now: Date) async -> CoachReply.Facts {
        var facts = CoachReply.Facts()
        if let previous, !previous.items.isEmpty {
            facts.isLogged = previous.isLogged
            facts.foods = previous.items.map { item in
                let source = switch item.food.origin {
                case .published: "the restaurant's own nutrition guide"
                case .estimated(let s): "an estimate from similar dishes at \(s.estimate.restaurants) other restaurants, so it could be \(s.estimate.range.lowerBound.kcalText) to \(s.estimate.range.upperBound.kcalText) calories"
                case .menu: "the restaurant's published numbers"
                default: "typical numbers in Tally's food database"
                }
                let n = item.food.food.nutrition(grams: item.food.grams)
                return .init(name: item.food.name, kcal: n.kcal, protein: n.protein, carbs: n.carbs, fat: n.fat, source: source)
            }
            if case .published(let source)? = previous.items.first?.food.origin,
               let place = previous.items.first?.spoken.place, let visit = await IntentEnvironment.visitRestaurant(place.name) {
                facts.restaurant = source.restaurant
                facts.lighter = visit.rows.filter { $0.kcal >= 200 && $0.protein >= 15 }.sorted { $0.kcal < $1.kcal }.prefix(3).map { ($0.name, $0.kcal) }
            }
        }
        let progress = await IntentEnvironment.progress(DiaryActions(context: context, now: { now }))
        facts.day = IntentSpeech.left(progress)
        return facts
    }

    private static func mapped(_ meal: SpokenMeal, _ change: (inout SpokenItem) -> Void) -> SpokenMeal {
        SpokenMeal(groups: meal.groups.map { $0.map { var item = $0; change(&item); return item } }, meal: meal.meal)
    }

    /// A sentence the plain rules match clearly, food by food, is answered at once, and so is one whose foods are all in
    /// the restaurant's nutrition guide. Anything less goes to Apple Intelligence, which can take a few seconds.
    private static func answer(_ text: String, _ previous: Previous?, _ context: ModelContext, _ now: Date,
                               _ understand: @escaping @MainActor (String) async -> SpokenMeal,
                               adjust: @escaping (SpokenMeal) -> SpokenMeal) async -> Message.Content {
        let spoken = adjust(MealParser.parse(text))
        let result = await MealResolver.resolve(spoken, context: context, now: now)
        if !result.found.isEmpty, result.allClear { return await resolve(spoken, previous, context, now) }
        // Both take a few seconds, so they start together.
        let understanding = Task { await understand(text) }
        if await RestaurantLookup.knows(spoken, limit: .seconds(20)) {
            understanding.cancel()
            return await resolve(spoken, previous, context, now)
        }
        return await resolve(adjust(await understanding.value), previous, context, now, said: text)
    }

    /// Finds these foods, together with the ones already found.
    private static func resolve(_ spoken: SpokenMeal, _ previous: Previous?, _ context: ModelContext, _ now: Date,
                                said text: String = "", order: [SpokenItem]? = nil, isPhoto: Bool = false) async -> Message.Content {
        var result = await MealResolver.resolve(spoken, context: context, now: now)
        if spoken.items.contains(where: { $0.place?.isChain == false }) {
            result = await RestaurantLookup.fill(result, spoken: spoken, limit: .seconds(30))
        }
        // A corrected food goes where the old one was: first.
        let isPhoto = isPhoto || previous?.isPhoto == true
        let found = result.found.map { Lookup.Item(food: $0, inPhoto: isPhoto) }
        var items = found + (previous?.items ?? [])
        if let order {
            func at(_ item: Lookup.Item) -> Int { order.firstIndex(of: item.spoken) ?? .max }
            items = items.enumerated().sorted { (at($0.element), $0.offset) < (at($1.element), $1.offset) }.map(\.element)
        }
        let missing = spoken.items.filter { result.missing.contains($0.name) } + (previous?.missing ?? [])
        guard !items.isEmpty else {
            let foods = spoken.items.isEmpty ? [SpokenItem(name: text)] : missing
            return .notFound(query: spoken.items.first?.name ?? text, said: foods)
        }
        return .found(Lookup(items: items, unresolved: missing, isPhoto: isPhoto, meal: spoken.meal ?? previous?.meal ?? Meal.current(at: now),
                             replaces: previous?.id))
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
            lookup.items[i].sizing = nil
        }
    }

    func swap(_ item: Lookup.Item, to summary: FoodSummary, in id: UUID, context: ModelContext, now: Date = .now) async {
        guard let new = await MealResolver.swap(item.food, to: summary, context: context, now: now) else { return }
        update(id) { lookup in
            guard lookup.logged == nil, let i = lookup.items.firstIndex(where: { $0.id == item.id }) else { return }
            let old = lookup.items[i]
            lookup.items[i].food = new
            if let sizing = old.sizing {
                var fresh = Lookup.Item(food: new, inPhoto: true)
                fresh.resize(sizing.size)
                lookup.items[i].sizing = fresh.sizing
                lookup.items[i].food = fresh.food
            }
        }
    }

    func setSize(_ size: Size, item: UUID, in id: UUID) {
        update(id) { lookup in
            guard lookup.logged == nil, let i = lookup.items.firstIndex(where: { $0.id == item }) else { return }
            lookup.items[i].resize(size)
        }
    }

    /// The photo's food was something else. Its size stays.
    func rename(_ item: Lookup.Item, to name: String, in id: UUID, context: ModelContext, now: Date = .now) async {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        change(id, item.id) { $0.isChanging = true }
        var said = MealParser.item(name) ?? SpokenItem(name: name.lowercased())
        said.place = item.spoken.place
        let answer = await Self.resolve(SpokenMeal(groups: [Self.searchable([said])], meal: nil), nil, context, now, isPhoto: true)
        update(id) { lookup in
            guard let i = lookup.items.firstIndex(where: { $0.id == item.id }) else { return }
            guard case .found(let new) = answer else {
                lookup.items.remove(at: i)
                lookup.unresolved.append(said)
                return
            }
            let size = lookup.items[i].sizing?.size
            lookup.items.replaceSubrange(i...i, with: new.items.map { new in
                var new = new
                if let size { new.resize(size) }
                return new
            })
        }
    }

    /// Adds a food the photo showed that wasn't named.
    func addSeen(_ name: String, in id: UUID, context: ModelContext, now: Date = .now) async {
        guard let place = lookup(id).map(\.place) else { return }
        update(id) { $0.alsoSeen.removeAll { $0 == name } }
        let said = SpokenItem(name: name, place: place)
        let answer = await Self.resolve(SpokenMeal(groups: [Self.searchable([said])], meal: nil), nil, context, now, isPhoto: true)
        update(id) { lookup in
            guard lookup.logged == nil else { return }
            if case .found(let new) = answer { lookup.items += new.items } else { lookup.unresolved.append(said) }
        }
    }

    private func change(_ id: UUID, _ item: UUID, _ change: (inout Lookup.Item) -> Void) {
        update(id) { lookup in
            guard let i = lookup.items.firstIndex(where: { $0.id == item }) else { return }
            change(&lookup.items[i])
        }
    }

    // MARK: The diary

    /// Adds the foods to today as one log, so one undo removes them all.
    func add(_ id: UUID, actions: DiaryActions) {
        guard let lookup = lookup(id), lookup.logged == nil, lookup.isReady else { return }
        let items = lookup.items.map { (food: $0.food.food, quantity: $0.food.quantity, portion: $0.food.portion) }
        // A corrected meal takes the place of the one already added.
        var old = lookup.replaces
        while let id = old, let before = self.lookup(id) {
            undo(id, actions: actions)
            old = before.replaces
        }
        guard let logged = actions.logFoods(items, meal: lookup.meal) else { return }
        update(id) { $0.logged = logged }
    }

    func undo(_ id: UUID, actions: DiaryActions) {
        guard let logged = lookup(id)?.logged else { return }
        actions.undo(logged)
        update(id) { $0.logged = nil }
    }
}

extension SpokenItem {
    /// As the model is shown it.
    var reading: MealReading.Food {
        MealReading.Food(name: phrase ?? name, amount: phrase == nil ? quantity : nil, place: place?.name, without: without)
    }

    /// A food the model read, in the words the menu search knows. `old` is the food it was.
    init(_ entry: MealReading.Entry, was old: SpokenItem?) {
        let first = entry.food.name.split(separator: " ").first.map(String.init) ?? ""
        // The rules know a "double egg" may be two eggs, or a dish's name.
        var item = ["double", "triple", "single"].contains(first) ? MealParser.item(entry.food.name) ?? SpokenItem(name: entry.food.name)
            : SpokenItem(name: entry.food.name)
        if let amount = entry.food.amount, item.phrase == nil || amount != 1 { item.quantity = amount }
        item.unit = entry.unit ?? (old?.name == item.name ? old?.unit : nil)
        item.without = entry.food.without
        if let place = entry.food.place {
            item.place = old?.place?.name == place ? old?.place : PlaceParser.segments(" at " + MealParser.normalize(place)).compactMap(\.place).first ?? SpokenPlace(name: place.lowercased(), isChain: false)
        }
        self = item
    }
}

extension DishSource {
    /// Where the numbers come from, and how sure they are.
    func note(for dish: String) -> String {
        let place = !located ? "I couldn't find \(restaurant) in Maps."
            : menu == nil ? "I couldn't find \(dish) on a menu I could read for \(restaurant)."
            : "Found on \(restaurant)'s menu."
        let like = comparedAs.map { " (\($0))" } ?? ""
        let from = estimate.restaurants == 1 ? "a similar dish\(like) at another restaurant"
            : "similar dishes\(like) at \(estimate.restaurants) restaurants"
        return "\(place) Estimated from \(from): probably \(estimate.range.lowerBound.kcalText)–\(estimate.range.upperBound.kcalText) kcal."
    }
}
