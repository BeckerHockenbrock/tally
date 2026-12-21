import Foundation
import FoundationModels
import os

/// Reads one message of the Coach's conversation, knowing the meal so far, with Apple Intelligence's on-device model.
///
/// It's a small model, so it gets a small job: say what kind of message this is, and label each food named in it. Code
/// puts the meal together from that, and drops anything that wasn't said.
struct MealReading: Equatable, Sendable {
    /// One food named in a message.
    struct Mention: Equatable, Sendable {
        var name: String
        /// nil when no amount was said.
        var amount: Double?
        var unit: String?
        /// They said they didn't have it.
        var isLeftOut = false
        /// The food in the meal so far this is about, from 0. nil for a food of its own.
        var about: Int?
    }

    enum Kind: Equatable, Sendable { case newMeal, change, question }

    var kind: Kind
    /// As said, when one was.
    var place: String?
    var mentions: [Mention]

    /// A food in the meal so far, as the model is shown it.
    struct Food: Equatable, Sendable {
        var name: String
        var amount: Double?
        var place: String?
        var without: [String] = []
    }

    /// The meal after this message. `from` is which food of the meal before each one was, so an untouched one stays exactly as it is.
    struct Entry: Equatable, Sendable {
        var food: Food
        var unit: String?
        var from: Int?
        var isChanged: Bool
    }

    func applied(to meal: [Food]) -> [Entry] {
        var entries: [Entry?] = kind == .newMeal ? [] : meal.indices.map { Entry(food: meal[$0], from: $0, isChanged: false) }
        let old = entries.count
        let usual = place ?? (kind == .newMeal ? nil : meal.first?.place)
        if kind == .change, let place {
            // "It was from Denny's": the same foods, somewhere else.
            if !mentions.contains(where: { $0.about == nil && !$0.isLeftOut }) {
                for i in entries.indices where entries[i]?.food.place != place {
                    entries[i]?.food.place = place
                    entries[i]?.isChanged = true
                }
            }
        }
        var last: Int?
        for mention in mentions {
            let about = mention.about.flatMap { (0..<old).contains($0) ? $0 : nil }
            if mention.isLeftOut {
                if let about, let food = entries[about]?.food, Self.isSame(food.name, mention.name) {
                    entries[about] = nil
                } else if let host = about ?? last ?? entries.firstIndex(where: { $0 != nil }), entries[host] != nil {
                    // Part of another food.
                    entries[host]?.food.without.append(mention.name)
                    entries[host]?.isChanged = true
                }
            } else if let about, var entry = entries[about] {
                entry.food.name = mention.name
                entry.food.amount = mention.amount ?? entry.food.amount
                entry.food.place = place ?? entry.food.place
                entry.unit = mention.unit
                entry.isChanged = true
                entries[about] = entry
                last = about
            } else {
                entries.append(Entry(food: Food(name: mention.name, amount: mention.amount, place: usual), unit: mention.unit, isChanged: true))
                last = entries.count - 1
            }
        }
        return entries.compactMap { $0 }
    }

    static func isSame(_ a: String, _ b: String) -> Bool { MealFollowUp.isSame(a, b) }

    // MARK: The model

    static let instructions = """
        You read messages to a food diary. You see the meal so far, numbered, and a new message. Label the message, then list every food \
        or drink the message names, in order, each once, including sides, toppings, sauces and drinks.

        kind:
        question = they ask something ("how much sugar is in it?", "what's a good snack?").
        change = they fix, add to or take from the meal so far ("it was a large", "also a cookie", "no onions").
        newMeal = they tell what they ate at another time, or there is no meal so far.

        For each food:
        food = its name in their own words, with the words that say which one it is.
        amount = how many or how much they ate: 0 if they didn't say, 0.5 for half or for sharing with one person.
        eaten = no when they skipped it, threw it out, gave it away or had it left off.
        number = the food in the meal so far that this one is, or takes the place of. 0 when it is another food.

        Examples:
        Meal so far: nothing. Message: "had a club sandwich at Lou's but no tomato, a side of three pickles with some ranch on it"
        newMeal, restaurant Lou's, foods: club sandwich amount 0 eaten yes number 0; tomato amount 0 eaten no number 0; \
        pickle amount 3 eaten yes number 0; ranch amount 0 eaten yes number 0
        Meal so far: 1. 1 hot dog 2. 1 lemonade. Message: "that's wrong, it was a corn dog"
        change, foods: corn dog amount 0 eaten yes number 1
        Meal so far: 1. 1 hot dog 2. 1 lemonade. Message: "you missed the onion rings and I only drank half the lemonade"
        change, foods: onion rings amount 0 eaten yes number 0; lemonade amount 0.5 eaten yes number 2
        Meal so far: 1. 1 hot dog 2. 1 lemonade. Message: "it had chili on it but no bun"
        change, foods: chili amount 0 eaten yes number 0; bun amount 0 eaten no number 0
        Meal so far: 1. 1 hot dog 2. 1 lemonade. Message: "never drank the lemonade"
        change, foods: lemonade amount 0 eaten no number 2
        Meal so far: 1. 1 hot dog. Message: "it was from Sam's"
        change, restaurant Sam's, no foods
        Meal so far: 1. 1 hot dog. Message: "then for lunch two tamales"
        newMeal, foods: tamale amount 2 eaten yes number 0
        Meal so far: 1. 1 hot dog. Message: "how much salt is in that"
        question, no foods
        """

    /// Loaded ahead by `prewarm` for the next message.
    @MainActor private static var ready: LanguageModelSession?
    private static let log = Logger(subsystem: "com.tally", category: "reading")

    /// Loads the model before it's needed, when the coach opens.
    @MainActor static func prewarm() {
        guard MealUnderstanding.isModelAvailable, ready == nil else { return }
        let session = LanguageModelSession(instructions: instructions)
        ready = session
        // Off the main thread, so opening the coach never waits for it.
        Task.detached(priority: .utility) { session.prewarm() }
    }

    /// nil when the model isn't there, fails, or takes more than `patience`: the plain rules answer then.
    @MainActor static func read(_ text: String, meal: [Food], patience: Duration) async -> MealReading? {
        guard MealUnderstanding.isModelAvailable else { return nil }
        // A session of its own: one that's still warming up can stall.
        let session = LanguageModelSession(instructions: instructions)
        let start = ContinuousClock.now
        let reading = await RestaurantLookup.first(within: patience) { () -> MealReading? in
            do { return try await read(text, meal: meal, session: session) } catch {
                log.error("Couldn't read it after \(start.duration(to: .now)), cancelled \(Task.isCancelled): \(String(reflecting: error))")
                return nil
            }
        } ?? nil
        log.info("Read in \(start.duration(to: .now)), \(reading == nil ? "by the rules" : "by the model")")
        return reading
    }

    static func prompt(_ text: String, meal: [Food]) -> String {
        let foods = meal.enumerated().map { i, food in
            "\(i + 1). \((food.amount ?? 1).formatted()) \(food.name)" + (food.without.isEmpty ? "" : " without \(food.without.joined(separator: ", "))")
        }
        return "Meal so far: \(foods.isEmpty ? "nothing" : foods.joined(separator: " ")). Message: \"\(text)\""
    }

    static func read(_ text: String, meal: [Food], session: LanguageModelSession? = nil) async throws -> MealReading {
        let session = session ?? LanguageModelSession(instructions: instructions)
        let answer = try await session.respond(to: prompt(text, meal: meal), generating: GeneratedReading.self,
                                               options: GenerationOptions(sampling: .greedy))
        return await withForgotten(checked(answer.content, said: text, meal: meal), said: text)
    }

    /// The model sometimes loses a food. One the rules heard, that Tally knows as a food, is put back.
    static func withForgotten(_ reading: MealReading, said text: String) async -> MealReading {
        guard reading.kind == .newMeal, let db = FoodDatabase.shared else { return reading }
        var reading = reading
        for item in MealParser.parse(text).items where FoodSearch.tokens(item.name).count <= 4 {
            let words = Set(FoodSearch.tokens(item.name).map(FoodSearch.singular))
            let have = reading.mentions.flatMap { FoodSearch.tokens($0.name) }.map(FoodSearch.singular)
            guard !words.isEmpty, words.isDisjoint(with: have), !words.isSubset(of: Words.notFoods), let top = await db.search(item.name + " ", limit: 1).first,
                  words.isSubset(of: FoodSearch.tokens(top.name).map(FoodSearch.singular)) else { continue }
            reading.mentions.append(Mention(name: item.name, amount: item.quantity, unit: item.unit))
        }
        return reading
    }

    /// What the model answered, checked against the words of the message: it invents places, says a food wasn't eaten when
    /// nothing says so, and loses foods.
    static func checked(_ g: GeneratedReading, said text: String, meal: [Food]) -> MealReading {
        let words = Words(text)
        // "Lunch: a tuna sandwich" is another meal.
        let named = text.range(of: #"^\W*(?:then |and |later )?(?:for )?(?:breakfast|lunch|dinner|supper|snack)\b\s*(?::|,|-|was\b|i\b|had\b)"#,
                               options: [.regularExpression, .caseInsensitive]) != nil
        let kind: Kind = switch g.kind {
        case .question: .question
        case .newMeal: .newMeal
        case .change: meal.isEmpty || named ? .newMeal : .change
        }
        guard kind != .question else { return MealReading(kind: .question, mentions: []) }
        let rules = MealParser.parse(text).items

        var place = g.restaurant.flatMap { name -> String? in
            let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
            return words.has(all: name) && !["home", "work", "school"].contains(name.lowercased()) ? name : nil
        }
        // The rules know "from Joe's Diner" reliably. In a change they'd take "not Wendy's" for a place too.
        let said = Set(rules.compactMap { $0.place?.name })
        // The model also shortens "franklin barbecue in austin", losing which one it is.
        if said.count == 1, let whole = said.first, place.map({ whole.count > $0.count && whole.lowercased().hasPrefix($0.lowercased()) }) ?? true { place = whole }

        var mentions: [Mention] = []
        for item in g.foods {
            var name = item.food.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            // The model tidies "cheese" into "cheddar cheese": keep the words that were said.
            let heard = name.split(separator: " ").drop { (MealParser.number(String($0)) ?? 0) >= 1 && !["double", "triple"].contains($0) }
                .filter { words.has(any: String($0)) }.joined(separator: " ")
            guard !heard.isEmpty, FoodSearch.tokens(heard).contains(where: { Double($0) == nil }) else { continue }
            if FoodSearch.tokens(heard).count < FoodSearch.tokens(name).count || (MealParser.number(String(name.prefix { $0 != " " })) ?? 0) >= 1 { name = heard }
            if let place, words.isOnly(name, partOf: place) { continue }
            if let first = name.range(of: #"^(?:the|some|my|an?) "#, options: .regularExpression) { name.removeSubrange(first) }
            // "Glass of wine" is a glass, of wine.
            var unit: String?
            if let of = name.range(of: " of "), let known = MealParser.units[String(name[..<of.lowerBound])] {
                unit = known
                name = String(name[of.upperBound...])
            }
            // The menu search takes a size as an amount: "medium fries" is a medium, of fries.
            if let first = name.split(separator: " ").first.map(String.init), first.count < name.count,
               let known = MealParser.units[first] ?? (MenuLookup.sizes.contains(first) ? first : nil) {
                unit = known
                name = String(name.dropFirst(first.count + 1))
            }
            // "Dinner" and "large" aren't foods.
            guard !FoodSearch.tokens(name).allSatisfy({ Words.notFoods.contains(FoodSearch.singular($0)) || MealParser.units[$0] != nil }),
                  !mentions.contains(where: { $0.name == name }) else { continue }

            // It drops the "double" of a "double egg", which may be the dish's name.
            if unit == nil, let much = words.multiple(before: name) { name = much + " " + name }

            let clause = words.clause(of: name)
            let leftOut = !words.has(Words.part, in: clause) && words.isAfter(item.eaten ? Words.gone : Words.leftOut, name, orEnds: !item.eaten)
            var mention = Mention(name: name, unit: unit, isLeftOut: leftOut && !words.has(["finish"], in: clause))
            mention.about = item.number > 0 && item.number <= meal.count ? item.number - 1 : nil
            if kind == .change {
                let same = meal.firstIndex { MealReading.isSame($0.name, name) }
                if let about = mention.about, !MealReading.isSame(meal[about].name, name) {
                    // "It had bacon on it" adds to the burger; "it was a corn dog" takes its place.
                    if let same { mention.about = same } else if !mention.isLeftOut, !words.has(Words.corrects, in: nil) || words.has(Words.adds, in: nil) { mention.about = nil }
                } else if mention.about == nil, let same, !words.has(Words.another, in: clause) {
                    mention.about = same
                }
            } else {
                mention.about = nil
            }
            if let about = mention.about, !mention.isLeftOut {
                let old = Set(FoodSearch.tokens(meal[about].name).map(FoodSearch.singular)), new = Set(FoodSearch.tokens(name).map(FoodSearch.singular))
                if new.isSubset(of: old), !words.has(["not", "wasnt", "wrong"], in: nil) {
                    // "Only one glass of wine" is still the red wine.
                    mention.name = meal[about].name
                } else if new.isDisjoint(with: old), let kind = FoodSearch.tokens(meal[about].name).last, old.count > 1, words.has(all: kind),
                          !words.has(["not", "wasnt"], in: nil) {
                    // "3 tacos and they were al pastor" are al pastor tacos.
                    mention.name += " " + kind
                }
            }
            let measured = words.measure(before: name)
            if mention.unit == nil { mention.unit = measured.unit }
            if item.amount > 0, !(item.amount < 1 && words.isIn(name, ["quarter", "half", "third"])), words.says(item.amount, of: name, others: g.foods.map(\.food)) { mention.amount = item.amount }
            else if let counted = measured.count { mention.amount = counted }
            // "100g of rice" is 100, whatever the model made of it.
            if mention.unit != nil, let counted = measured.count { mention.amount = counted }
            mentions.append(mention)
        }

        // What the rules heard and the model lost.
        if kind == .newMeal {
            for rule in rules {
                for left in rule.without where !mentions.contains(where: { MealReading.isSame($0.name, left) }) {
                    let host = mentions.firstIndex { !$0.isLeftOut && MealReading.isSame($0.name, rule.name) }
                    mentions.insert(Mention(name: left, isLeftOut: true), at: host.map { $0 + 1 } ?? mentions.count)
                }
            }
        }
        return MealReading(kind: kind, place: place, mentions: mentions)
    }

    /// The message's own words, to check the model by.
    private struct Words {
        /// Each part of the message that says one thing, as singular words.
        let clauses: [[String]]
        let all: Set<String>

        static let leftOut: Set<String> = ["no", "not", "without", "minus", "skip", "skipped", "skipping", "threw", "tossed", "gave", "give", "never", "left",
                                           "hold", "held", "except", "remove", "removed", "delete", "off", "out", "didnt", "wasnt", "dont", "werent",
                                           "didn", "wasn", "don", "weren", "hadn", "instead"]
        /// These say so by themselves: "gave the toast to my kid".
        static let gone: Set<String> = ["skip", "skipped", "threw", "tossed", "gave", "didnt", "delete", "remove", "hold"]
        static let notFoods: Set<String> = ["breakfast", "lunch", "dinner", "supper", "snack", "meal", "food", "drink", "large", "medium", "small", "side", "order", "half", "one"]
        static let corrects: Set<String> = ["wrong", "actually", "was", "were", "its", "it's", "that's", "not", "make", "change", "meant", "instead", "sorry", "should",
                                            "swap", "replace", "called", "no", "nope", "wait"]
        static let adds: Set<String> = ["too", "also", "forgot", "missed", "add", "plus", "on"]
        static let another: Set<String> = ["another", "more", "also", "second", "extra"]
        static let part: Set<String> = ["half", "quarter", "third", "split", "shared", "share", "some", "few", "bite", "part", "most", "fourth"]

        init(_ text: String) {
            let s = MealParser.normalize(text).replacingOccurrences(
                of: #"[,.;!?]+|\b(?:but|plus|then|with)\b|\band\s+(?=(?:i|a|an|the|my|there|two|three|four|five|six|split|shared|\d+)\b)"#,
                with: " | ", options: .regularExpression)
            clauses = s.components(separatedBy: "|")
                .map { $0.split(separator: " ").flatMap { word -> [String] in
                    let word = FoodSearch.singular(String(word)), tokens = FoodSearch.tokens(word).map(FoodSearch.singular)
                    return tokens == [word] ? tokens : [word] + tokens
                } }
                .filter { !$0.isEmpty }
            all = Set(clauses.joined())
        }

        private func singular(_ text: String) -> [String] { FoodSearch.tokens(text).map(FoodSearch.singular) }
        func has(any text: String) -> Bool { singular(text).contains(where: all.contains) }
        func has(all text: String) -> Bool { let words = singular(text); return !words.isEmpty && words.allSatisfy(all.contains) }
        func isOnly(_ name: String, partOf place: String) -> Bool { Set(singular(name)).subtracting(["the"]).isSubset(of: singular(place)) }
        /// "A salad, hold the croutons" leaves out the croutons, not the salad.
        func isAfter(_ cues: Set<String>, _ name: String, orEnds: Bool) -> Bool {
            guard let clause = clause(of: name), let cue = clauses[clause].firstIndex(where: cues.contains),
                  let at = clauses[clause].firstIndex(where: singular(name).contains) else { return false }
            // "The fries I skipped."
            return at > cue || orEnds && cue == clauses[clause].count - 1
        }

        /// Which part names this food: the one with the most of its words.
        func clause(of name: String) -> Int? {
            let words = Set(singular(name))
            let counts = clauses.map { words.intersection($0).count }
            guard let most = counts.max(), most > 0 else { return nil }
            return counts.firstIndex(of: most)
        }

        func has(_ cues: Set<String>, in clause: Int?) -> Bool {
            let words = clause.map { Set(clauses[$0]) } ?? all
            return !words.isDisjoint(with: cues.union(cues.map(FoodSearch.singular)))
        }

        func isIn(_ name: String, _ words: Set<String>) -> Bool { !words.isDisjoint(with: singular(name)) }

        func multiple(before name: String) -> String? {
            guard let clause = clause(of: name), let first = singular(name).first, let at = clauses[clause].firstIndex(of: first), at > 0,
                  ["single", "double", "triple"].contains(clauses[clause][at - 1]) else { return nil }
            return clauses[clause][at - 1]
        }

        /// What's right before a food: "two eggs over easy", "2 slices of toast", "6 oz sirloin", "100g rice".
        func measure(before name: String) -> (count: Double?, unit: String?) {
            guard let clause = clause(of: name), let first = singular(name).first, let at = clauses[clause].firstIndex(of: first) else { return (nil, nil) }
            var before = Array(clauses[clause][..<at])
            if before.last == "of" { before.removeLast() }
            var unit: String?
            if let last = before.last {
                let letters = String(last.drop { $0.isNumber || $0 == "." })
                if let known = MealParser.units[letters] {
                    unit = known
                    before.removeLast()
                    if letters.count < last.count { return (Double(last.dropLast(letters.count)), unit) }
                }
            }
            guard let word = before.last, !["double", "triple", "single", "a", "an"].contains(word) else { return (nil, unit) }
            return (MealParser.number(word), unit)
        }

        /// Whether an amount was said for this food. "Split a horchata" doesn't halve the burrito.
        func says(_ amount: Double, of name: String, others: [String]) -> Bool {
            guard let clause = clause(of: name) else { return false }
            // "Ate about half of it" is about the food before it.
            var near = [clause]
            for next in clauses.indices.dropFirst(clause + 1) {
                guard !others.contains(where: { self.clause(of: $0) == next }) else { break }
                near.append(next)
            }
            if amount < 1 { return near.contains { has(Self.part, in: $0) } || clauses.joined().contains { Double($0) == amount } }
            guard amount != 1 else { return true }
            return near.contains { i in clauses[i].contains { MealParser.number($0) == amount || Double($0) == amount } || (i == clause && has(["couple", "few", "dozen"], in: i)) }
        }
    }
}

@Generable
struct GeneratedReading: Sendable {
    @Generable enum Kind: Sendable { case question, change, newMeal }
    var kind: Kind
    @Guide(description: "The restaurant or store, only when the message names one")
    var restaurant: String?
    @Guide(description: "Every food and drink the message names")
    var foods: [GeneratedMention]
}

@Generable
struct GeneratedMention: Sendable {
    var food: String
    var amount: Double
    var eaten: Bool
    var number: Int
}
