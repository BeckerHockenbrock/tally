import Foundation

/// Where a food came from, as said: a chain whose menu Tally has, or any other place.
struct SpokenPlace: Hashable, Sendable {
    /// "Chipotle" for a chain, else the words said ("joe's diner").
    var name: String
    /// A chain in the food database, so its menu can be searched.
    var isChain: Bool
}

/// The restaurant chains in the food database, found from however they're said ("mcdonalds", "chick fil a", "bk").
struct ChainNames: Sendable {
    /// Read once from the bundled database.
    static let shared = ChainNames(FoodDatabase.shared?.chains ?? [])

    private let byKey: [String: String]
    private static let longest = 5

    init(_ chains: [(name: String, aliases: [String])]) {
        var keys: [String: String] = [:]
        // Names first, so one chain's nickname never hides another's name.
        for chain in chains { keys[Self.key(chain.name)] = keys[Self.key(chain.name)] ?? chain.name }
        for chain in chains {
            for alias in chain.aliases where !Self.key(alias).isEmpty {
                keys[Self.key(alias)] = keys[Self.key(alias)] ?? chain.name
            }
        }
        keys[""] = nil
        byKey = keys
    }

    /// Letters and digits only, so "chick-fil-a", "Chick fil A" and "chickfila" are the same.
    static func key(_ text: String) -> String {
        FoodSearch.tokens(text).filter { $0 != "and" }.joined()
    }

    func match(_ text: String) -> String? {
        let key = Self.key(text)
        return key.isEmpty ? nil : byKey[key]
    }

    /// The chain named by the first words, longest first ("taco bell and a coke" → Taco Bell, 2 words).
    func prefix(of words: [String]) -> (name: String, count: Int)? {
        for n in stride(from: min(Self.longest, words.count), through: 1, by: -1) {
            // `key` drops "and", so "chipotle and" must not take the "and" that separates foods.
            guard words[n - 1] != "and" else { continue }
            if let name = match(words.prefix(n).joined(separator: " ")) { return (name, n) }
        }
        return nil
    }
}

/// Finds "at Chipotle", "from Joe's Diner" and "went to Subway" in a sentence already normalized by `MealParser`.
enum PlaceParser {
    /// A stretch of the sentence and where its foods came from.
    struct Segment: Equatable {
        var text: String
        var place: SpokenPlace?
    }

    private static let lead =
        #"(?:^|\s)(?:(?:and|then)\s)?(?:(?:i|we)\s)?(?:just\s)?(?:went to|stopped by|stopped at|ate at|was at|were at|at|from)\s"#
    /// Words that end a place Tally doesn't know ("joe's diner with fries").
    private static let stops: Set<String> = ["and", "with", "i", "we", "for", "then", "plus", "but", "where", "at", "from",
                                             "without", "minus", "no", "except", "it's", "had", "got", "ate", "today", "tonight", "yesterday", "this", "earlier"]
    /// After "at" or "from", but not a place to look up.
    private static let notPlaces: Set<String> = [
        "home", "house", "work", "school", "scratch", "concentrate", "fridge", "freezer", "noon", "midnight", "night",
        "morning", "party", "gym", "office", "mom's", "dad's", "moms", "dads", "friend's", "friends", "store", "restaurant",
    ]

    static func segments(_ text: String, chains: ChainNames = .shared) -> [Segment] {
        var pieces: [String] = []
        var places: [SpokenPlace?] = []
        var rest = text
        var before = ""
        while let r = rest.range(of: lead, options: .regularExpression) {
            let clause = rest[r.upperBound...].prefix { $0 != "," }
            var words = clause.split(separator: " ").map(String.init)
            var skipped = 0
            while let first = words.first, words.count > 1, ["the", "a", "my", "our"].contains(first) {
                words.removeFirst()
                skipped += 1
            }
            let place: SpokenPlace?
            let used: Int
            if let chain = chains.prefix(of: words) {
                place = SpokenPlace(name: chain.name, isChain: true)
                used = chain.count
            } else {
                let name = Array(words.prefix { !stops.contains($0) }.prefix(7))
                guard !name.isEmpty else {
                    // "from" with nothing after it: leave it in and look further on.
                    before += rest[..<r.upperBound]
                    rest = String(rest[r.upperBound...])
                    continue
                }
                let real = !name.contains(where: notPlaces.contains) && name[0].first?.isNumber != true
                place = real ? SpokenPlace(name: name.joined(separator: " "), isChain: false) : nil
                used = name.count
            }
            pieces.append(before + rest[..<r.lowerBound])
            places.append(place)
            before = ""
            let left = clause.split(separator: " ").dropFirst(skipped + used).joined(separator: " ")
            let after = rest[r.upperBound...].dropFirst(clause.count)
            rest = " " + left + after
        }
        pieces.append(before + rest)
        guard !places.isEmpty else { return [Segment(text: text, place: nil)] }

        // One place is for everything said, wherever it is in the sentence.
        if places.count == 1 {
            // Said first ("at chipotle i had"), it's its own clause.
            let opens = MealParser.trimEdges(pieces[0]).isEmpty
            return [Segment(text: pieces.joined(separator: opens ? ", " : " "), place: places[0])]
        }
        // Several: each is for the foods after it when the sentence opens with one ("at Starbucks a latte, then at
        // Chipotle a bowl"), else for the foods before it ("a latte from Starbucks and a bowl from Chipotle").
        if MealParser.trimEdges(pieces[0]).isEmpty {
            return zip(pieces.dropFirst(), places).map { Segment(text: $0, place: $1) }
        }
        var out = zip(pieces, places).map { Segment(text: $0, place: $1) }
        out[out.count - 1].text += " " + pieces.last!
        return out
    }
}

/// Finds a food on one chain's menu, or among one store's products.
@MainActor
enum MenuLookup {
    struct Match {
        /// Best first.
        var foods: [FoodSummary]
        /// Whether the first is clearly the one meant.
        var clear: Bool
        /// The first is named just what was said, nothing more but a usual size.
        var exact: Bool
        /// The first is a combo, a topping or a kids' portion nobody asked for.
        var special: Bool
        /// The amount left to apply: "12 nuggets" matched to "12 Nuggets" is one of them.
        var quantity: Double?
        /// The size is already part of the food's name ("French Fries, Medium").
        var unitUsed: Bool
    }

    nonisolated static let sizes: Set<String> = ["small", "medium", "large", "regular", "short", "tall", "grande", "venti",
                                             "trenta", "mini", "extra", "xl"]
    /// The size meant when none is said.
    private static let usualSizes: Set<String> = ["medium", "grande", "regular"]
    /// Menu rows that are something else unless said: kids' portions, combos, add-ons.
    private static let specialWords: Set<String> = ["kid", "meal", "combo", "for", "add", "catering", "party", "family"]
    /// What a menu's portion says a row is, when its name doesn't.
    private static let kinds: Set<String> = ["pizza", "burger", "sandwich", "sub", "drink"]
    /// Short names menus spell out.
    private static let shorthand: [String: String] = ["guac": "guacamole", "coke": "coca cola", "pepperonis": "pepperoni"]

    static func find(_ item: SpokenItem, at place: SpokenPlace, personal: [FoodSearch.Personal]) async -> Match? {
        guard let db = FoodDatabase.shared else { return nil }
        let placeWords = Set(FoodSearch.tokens(place.name).map(FoodSearch.singular))
        func isHere(_ food: FoodSummary) -> Bool {
            guard let brand = food.brand else { return false }
            if place.isChain { return food.kind == "restaurant" && brand == place.name }
            let key = ChainNames.key(brand), said = ChainNames.key(place.name)
            guard !key.isEmpty else { return false }
            // A dish of theirs you've logged: "Zuni Café" for "zuni cafe in san francisco" too.
            if food.kind == CustomFood.source { return said.hasPrefix(key) }
            // Groceries sold under that name, when they're the food said: brisket isn't their brisket spice rub.
            guard key == said, let kind = SimilarDishes.kind(food.name) else { return false }
            return SimilarDishes.words(item.name).contains(kind)
        }
        // Spelled out first: "coke" is Coca Cola before it's Diet Coke.
        let spelled = item.name.split(separator: " ").map { shorthand[String($0)] ?? String($0) }.joined(separator: " ")
        let names = spelled == item.name ? [item.name] : [spelled, item.name]

        /// A match that's only a topping or a combo, kept in case nothing better turns up.
        var fallback: Match?
        func search(_ words: [String], sized: Bool, kind: String? = nil) async -> Match? {
            let text = (FoodSearch.tokens(place.name) + words).joined(separator: " ")
            let menu = await db.search(text + " ", limit: 60, personal: personal).filter { food in
                isHere(food) && hasWords(food, all: words)
                    && (kind == nil || food.defaultPortion?.label.lowercased().contains(kind!) == true)
            }
            guard !menu.isEmpty else { return nil }
            let match = rank(menu, query: words, placeWords: placeWords, quantity: item.quantity, unitUsed: sized)
            if !match.special { return match }
            if fallback == nil { fallback = match }
            return nil
        }

        for name in names {
            // "chipotle chicken bowl" at Chipotle: the chain's own words aren't part of the food, unless that's all of it.
            let said = FoodSearch.queryWords(name)
            let words = said.filter { !placeWords.contains(FoodSearch.singular($0)) }
            let query = words.isEmpty ? said : words
            let size = item.unit.flatMap { sizes.contains($0) ? $0 : nil }
            if let size, var match = await search([size] + query, sized: true) {
                // The other sizes are what to swap to.
                let others = await search(query, sized: false)?.foods ?? []
                match.foods += others.filter { !match.foods.contains($0) }
                return match
            }
            if let match = await search(query, sized: false) { return match }
            // "Pepperoni pizza" where the menu says "Pepperoni on Hand Tossed Crust", sold as "1/8 of pizza".
            if query.count > 1, let kind = query.last, kinds.contains(kind),
               let match = await search(Array(query.dropLast()), sized: false, kind: kind) { return match }
        }
        return fallback
    }

    /// Every word said is a whole word of the food's name.
    private static func hasWords(_ food: FoodSummary, all words: [String]) -> Bool {
        let name = FoodSearch.tokens(food.name)
        return words.allSatisfy { q in name.contains { FoodSearch.wordMatch(q, $0, isPrefix: false) >= 0.5 } }
    }

    static func rank(_ menu: [FoodSummary], query: [String], placeWords: Set<String>, quantity: Double?,
                     unitUsed: Bool) -> Match {
        let asked = Set(query.map(FoodSearch.singular))
        func extras(_ food: FoodSummary) -> Set<String> {
            Set(FoodSearch.tokens(food.name).map(FoodSearch.singular))
                .subtracting(asked).subtracting(placeWords).subtracting(FoodSearch.queryStopWords)
        }
        // Lower is closer: words not said, then combos and kids' portions, then sizes nobody named.
        func isSpecial(_ food: FoodSummary) -> Bool { !extras(food).isDisjoint(with: specialWords) }
        func distance(_ food: FoodSummary) -> Double {
            let extra = extras(food)
            var d = Double(extra.subtracting(sizes).filter { Double($0) == nil }.count)
            if isSpecial(food) { d += 6 }
            if !extra.intersection(sizes).subtracting(usualSizes).isEmpty { d += 0.5 }
            if let count = leadingCount(food.name) { d += count == quantity ? -2 : 3 }
            if food.verified { d -= 1 }
            return d
        }
        let ranked = menu.enumerated().map { ($0.offset, $0.element, distance($0.element)) }
            .sorted { $0.2 != $1.2 ? $0.2 < $1.2 : $0.0 < $1.0 }
            .map(\.1)
        let top = ranked[0]
        // Clear when nothing but the size is left unsaid, or it's the only thing by that name.
        let counted = leadingCount(top.name)
        let left = extras(top).filter { Double($0) == nil }
        let clear = ranked.count == 1 || left.isEmpty || (top.verified && left.isDisjoint(with: sizes) && left.count <= 1)
        // "12 count" portions are counted by `SpokenAmount`; a plain "1 serving" of "12 Nuggets" is counted here.
        let portionCounts = top.defaultPortion.flatMap { SpokenAmount.pieces($0, of: top.name) } != nil
        let amount = quantity.map { q in portionCounts ? q : q / (counted ?? 1) }
        // Combos aren't offered in place of a plain item.
        let offered = isSpecial(top) ? ranked : ranked.filter { !isSpecial($0) }
        return Match(foods: offered, clear: clear, exact: left.subtracting(sizes).isEmpty,
                     special: isSpecial(top), quantity: amount, unitUsed: unitUsed)
    }

    /// 12 of "12 Chick-fil-A Nuggets"; nil for "Chicken" and "2% Milk".
    static func leadingCount(_ name: String) -> Double? {
        guard let first = name.split(separator: " ").first, let n = Double(first), n > 1, n < 200 else { return nil }
        return n
    }

    private static let builds: [(ending: String, adds: [String])] = [
        ("burrito bowl", []), ("bowl", []), ("salad", []), ("burrito", [tortilla]),
    ]
    /// Only build-your-own menus list one by itself.
    static let tortilla = "flour tortilla"

    /// What "a burrito bowl" adds when its fillings are said separately ("with chicken and rice"): nothing, or a
    /// burrito's tortilla. nil for anything else.
    static func container(_ name: String) -> [String]? {
        builds.first { $0.ending == name }?.adds
    }

    /// Chains where you build your own list ingredients, not "chicken burrito bowl": the ingredients it names.
    /// A burrito adds its tortilla. nil when the name isn't built that way.
    static func parts(of name: String) -> [String]? {
        for build in builds where name.hasSuffix(" " + build.ending) {
            let filling = String(name.dropLast(build.ending.count + 1))
            return [filling] + build.adds
        }
        return nil
    }
}
