import Foundation

/// Swift port of scripts/foodsearch.py. Keep the two identical: both run scripts/data/search_golden.tsv.
enum FoodSearch {
    static let candidateLimit = 2000
    static let restaurantCandidateLimit = 500
    static let brandedCandidateLimit = 500
    /// Kinds ranked by whether their chain or brand is named in the query.
    static let brandedKinds: Set<String> = ["restaurant", "branded"]
    static let sourcePrior: [String: Double] = ["fndds": 1.0, "foundation": 0.4, "sr": 0.0]
    /// "mac and cheese" = "Mac & Cheese"; these are also slow to look up in FTS.
    static let queryStopWords: Set<String> = ["and", "with", "of"]
    static let brandStopWords: Set<String> = queryStopWords.union(["s", "the"])
    static let nicheWords: Set<String> = ["baby", "babyfood", "infant", "formula", "toddler"]
    static let substituteWords: Set<String> = ["meatless", "imitation", "substitute", "vegetarian", "vegan", "replacement"]
    /// Points for a food you log all the time (usage 1.0) that fully matches the query.
    static let usageBoost = 5.0
    /// Most of your own foods listed first ("Your foods"), ahead of the normal ranking.
    static let personalLimit = 5
    /// Words that don't make a product a variant: category nouns and default flavors. A named brand's product whose
    /// name is only these, the brand and the query ("Cheerios Cereal", "Lay's Regular", "Pringles Crisps Original")
    /// is its plain product (see `plainProductFirst`).
    static let plainProductWords: Set<String> = [
        "cereal", "cookie", "cookies", "cracker", "crackers", "chip", "chips", "crisp", "crisps", "bar",
        "bars", "snack", "snacks", "potato", "tortilla", "candy", "original", "regular", "classic", "plain", "the",
    ]
    /// Default flavors: they make a product that doesn't repeat its brand its plain product ("Crisps Original" by
    /// Pringles).
    static let defaultFlavorWords: Set<String> = ["original", "regular", "classic", "plain"]
    /// Brands and chains not named in a query about a generic food, before the generic foods run out.
    static let brandLimit = 2

    /// A food you've logged or scanned (`UserFood`), and how much you use it (`FoodUsage.score`).
    struct Personal: Sendable {
        let summary: FoodSummary
        let usage: Double
    }

    /// Candidate row as read from SQLite, before scoring.
    struct Candidate: Sendable {
        var summary: FoodSummary
        let niche: Bool
        let boost: Double
        var keywords: String? = nil       // nicknames that count as name words ("coke pepsi")
        var brandAliases: String? = nil   // "|"-separated phrases that also name the chain
        var usage = 0.0                   // FoodUsage.score: 0 never logged, → 1 logged often and lately
        var personal = false              // one of your foods (logged or scanned): a `Personal`
    }

    /// Lowercased ASCII runs of [a-z0-9%]; apostrophes are dropped first ("McDonald's" → "mcdonalds").
    static func tokens(_ text: String) -> [String] {
        var out: [String] = []
        var current = ""
        // "Café" and "jalapeño" are "cafe" and "jalapeno", as in the database's index; menus write ’ for '.
        let plain = text.utf8.allSatisfy { $0 < 128 } ? text
            : text.folding(options: .diacriticInsensitive, locale: nil).replacingOccurrences(of: "’", with: "'")
        for ch in plain.lowercased() where ch != "'" {
            if ch.isASCII, ch.isLetter || ch.isNumber || ch == "%" {
                current.append(ch)
            } else if !current.isEmpty {
                out.append(current)
                current = ""
            }
        }
        if !current.isEmpty { out.append(current) }
        return out
    }

    /// Query tokens minus filler words (unless that leaves nothing).
    static func queryWords(_ query: String) -> [String] {
        let words = tokens(query)
        let kept = words.filter { !queryStopWords.contains($0) }
        return kept.isEmpty ? words : kept
    }

    static func singular(_ word: String) -> String {
        if word.count > 4, word.hasSuffix("ies") { return String(word.dropLast(3)) + "y" }
        if word.count > 3, ["ches", "shes", "sses", "toes"].contains(where: word.hasSuffix) { return String(word.dropLast(2)) }
        if word.count > 3, word.hasSuffix("s"), !word.hasSuffix("ss") { return String(word.dropLast()) }
        return word
    }

    static func ftsQuery(_ words: [String], prefixLast: Bool, op: String = " ") -> String {
        var parts = words.map { "\"\($0)\"" }
        if prefixLast, !parts.isEmpty { parts[parts.count - 1] += "*" }
        return parts.joined(separator: op)
    }

    /// Shortest word that is prefix-matched against the grocery pack when it is the whole query.
    static let brandedMinPrefix = 3

    /// The grocery pack's FTS query, or nil to skip the pack. A lone 1–2 letter word being typed matches
    /// 100k–300k products as a prefix ("b*", "br*"), and ranking them all costs 0.2–1.5 s, so it is matched
    /// as a whole word instead ("v8" still finds V8). A lone single letter never names a brand: skipped.
    static func brandedFTSQuery(_ words: [String], prefixLast: Bool, op: String = " ") -> String? {
        guard words.count == 1, prefixLast, words[0].count < brandedMinPrefix else {
            return ftsQuery(words, prefixLast: prefixLast, op: op)
        }
        return words[0].count < 2 ? nil : ftsQuery(words, prefixLast: false, op: op)
    }

    /// 1.0 for the same word (ignoring plurals), 0.6 for a prefix of the word being typed, 0.5 for the end
    /// of a compound word ("burger" in "cheeseburger"), else 0.
    static func wordMatch(_ q: String, _ word: String, isPrefix: Bool) -> Double {
        if singular(word) == singular(q) { return 1.0 }
        if isPrefix, word.hasPrefix(q) { return 0.6 }
        if q.count >= 5, word.count > q.count, singular(word).hasSuffix(singular(q)) { return 0.5 }
        return 0.0
    }

    /// Query words that name the candidate's chain, or nil if the chain isn't typed. A chain is typed when
    /// every word of its name or of one of its aliases is in the query ("burger king", "bk", "cfa").
    static func chainWords(_ c: Candidate, queryWords: [String]) -> Set<String>? {
        let phrases = [c.summary.brand ?? ""] + (c.brandAliases ?? "").split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        var found = Set<String>()
        for phrase in phrases {
            let words = tokens(phrase).filter { !brandStopWords.contains($0) }
            guard !words.isEmpty,
                  words.allSatisfy({ w in queryWords.contains { wordMatch($0, w, isPrefix: false) > 0 } }) else { continue }
            for q in queryWords where words.contains(where: { wordMatch(q, $0, isPrefix: false) > 0 }) {
                found.insert(q)
            }
        }
        return found.isEmpty ? nil : found
    }

    /// For a product or chain item whose brand is named: (brand words, the other query words, whether the last of
    /// those is being typed). Once named, the brand's words are left out of the name matching, one query word per
    /// brand word: "chipotle chicken" scores "Chicken" as a match for "chicken", and "taco bell taco" is about
    /// "taco". The other words are [] for a query that is only the brand ("pringles"). (nil, queryWords,
    /// prefixLast) otherwise.
    static func brandRest(_ c: Candidate, queryWords: [String], prefixLast: Bool)
        -> (brandWords: Set<String>?, rest: [String], prefixLast: Bool) {
        guard brandedKinds.contains(c.summary.kind), let brandWords = chainWords(c, queryWords: queryWords) else {
            return (nil, queryWords, prefixLast)
        }
        var rest = queryWords
        for w in brandWords {
            if let i = rest.firstIndex(of: w) { rest.remove(at: i) }
        }
        return (brandWords, rest, prefixLast && !rest.isEmpty && rest.last == queryWords.last)
    }

    /// Whether every query word that isn't the candidate's named brand matches a word of its name or nicknames
    /// (always, for a query that is only the brand).
    static func matchesRest(_ c: Candidate, queryWords: [String], prefixLast: Bool) -> Bool {
        let (_, rest, restPrefix) = brandRest(c, queryWords: queryWords, prefixLast: prefixLast)
        let words = tokens(c.summary.name) + tokens(c.keywords ?? "")
        return rest.enumerated().allSatisfy { i, q in
            words.contains { wordMatch(q, $0, isPrefix: restPrefix && i == rest.count - 1) > 0 }
        }
    }

    static func score(_ c: Candidate, queryWords allQueryWords: [String], prefixLast allPrefixLast: Bool,
                      bm25Position: Double) -> Double {
        let name = c.summary.name
        let nameWords = tokens(name)
        guard !nameWords.isEmpty else { return -100 }
        var queryWords = allQueryWords
        var prefixLast = allPrefixLast
        let (brandWords, rest, restPrefix) = brandRest(c, queryWords: queryWords, prefixLast: prefixLast)
        if !rest.isEmpty {
            queryWords = rest
            prefixLast = restPrefix
        }
        var restaurantBonus = 0.0
        if brandedKinds.contains(c.summary.kind) {
            // Chains and brands only rank up when named ("burger king", not "burger").
            restaurantBonus = brandWords != nil ? 3.0 : -3.0
        }
        let n = queryWords.count
        let isPrefix = (0..<n).map { prefixLast && $0 == n - 1 }
        // Nicknames ("coke" for "Soda, cola") count as name words for matching, and so does a grocery brand when it
        // is the whole query: "pringles" matches Pringles' "Crisps Original" as well as Kellogg's "Pringles Crisps
        // Sriracha". (Chain menus keep favoring names with the chain's words: "pizza hut" opens with pizza.)
        let brandMatch = brandWords != nil && rest.isEmpty && c.summary.kind == "branded" ? tokens(c.summary.brand ?? "") : []
        let matchWords = nameWords + tokens(c.keywords ?? "") + brandMatch
        var matched = 0.0
        for (i, q) in queryWords.enumerated() {
            matched += matchWords.map { wordMatch(q, $0, isPrefix: isPrefix[i]) }.max() ?? 0
        }
        let fraction = matched / Double(n)
        var s = 3.0 * fraction

        // Head noun: the first word of the name ("Egg, whole" beats "Eggnog" and "Noodles, egg").
        let first = nameWords[0]
        var head = wordMatch(queryWords[0], first, isPrefix: isPrefix[0])
        if head == 0 {
            head = 0.5 * (queryWords.enumerated().map { wordMatch($1, first, isPrefix: isPrefix[$0]) }.max() ?? 0)
        }
        s += 3.0 * head

        // The name's first segment is exactly the query: "Banana, raw" beats "Banana split".
        let firstSegment = String(name.split(separator: ",", omittingEmptySubsequences: false).first ?? "")
        let queryKey = queryWords.map(singular)
        if tokens(firstSegment).map(singular) == queryKey {
            s += 2.0
        } else if let keywords = c.keywords, let bar = keywords.lastIndex(of: "|"),
                  keywords[keywords.index(after: bar)...].split(separator: ",", omittingEmptySubsequences: false)
                    .contains(where: { tokens(String($0)).map(singular) == queryKey }) {
            // Or a hand-written nickname (after the "|") is exactly the query ("cheerios" for "Cereal, toasted
            // oats"): it counts as the name's head and first segment.
            s += 3.0 * (1 - head) + 2.0
        }

        // The plain form of a food: "Pear, raw" beats "Pear, dried".
        let segments = name.split(separator: ",", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        if segments.count == 2, segments[1] == "raw" || segments[1] == "cooked" { s += 0.6 }

        // Shorter, more generic names first.
        s -= 0.15 * Double(max(0, nameWords.count - n))
        s += sourcePrior[c.summary.source] ?? 0
        s += c.boost * fraction  // a staple's boost only counts when the query is about it

        // Baby food, odd cuts: buried for one-word queries, fine once you're specific.
        if c.niche, n == 1, nicheWords.isDisjoint(with: queryWords) { s -= 6.0 }
        // "Chicken, meatless" only when you ask for a substitute.
        if !substituteWords.isDisjoint(with: nameWords), substituteWords.isDisjoint(with: queryWords) { s -= 1.5 }
        s += restaurantBonus

        s += 1.0 * bm25Position  // 1.0 for FTS's best match, ~0 for its worst candidate

        // Foods you've logged before, when the query is about them ("egg" doesn't lift "Eggplant" much).
        s += usageBoost * c.usage * fraction * fraction
        return s
    }

    /// Whether every query word matches a word of the food's name or brand (the last word as a prefix while
    /// typing): how your own foods join a search without FTS.
    static func personalMatches(_ food: FoodSummary, queryWords: [String], prefixLast: Bool) -> Bool {
        personalMatchQuality(food, queryWords: queryWords, prefixLast: prefixLast) != nil
    }

    /// Average best `wordMatch` of the query words against the food's name and brand (1.0 = every word whole),
    /// or nil if a word doesn't match at all.
    static func personalMatchQuality(_ food: FoodSummary, queryWords: [String], prefixLast: Bool) -> Double? {
        let words = tokens(food.name) + tokens(food.brand ?? "")
        var total = 0.0
        for (i, q) in queryWords.enumerated() {
            let isPrefix = prefixLast && i == queryWords.count - 1
            let best = words.map { wordMatch(q, $0, isPrefix: isPrefix) }.max() ?? 0
            if best == 0 { return nil }
            total += best
        }
        return total / Double(max(1, queryWords.count))
    }

    /// Gives candidates their usage, and appends your matching foods that FTS didn't return (Open Food Facts
    /// scans, products ranked past the candidate limit). Appended foods rank on name match and usage alone.
    static func addPersonal(_ personal: [Personal], to candidates: [Candidate], queryWords: [String],
                            prefixLast: Bool) -> [Candidate] {
        guard !personal.isEmpty else { return candidates }
        let bySource = Dictionary(personal.map { ($0.summary.sourceID, $0) }, uniquingKeysWith: { a, _ in a })
        var out = candidates
        var present = Set<String>()
        for i in out.indices {
            let id = out[i].summary.sourceID
            present.insert(id)
            if let p = bySource[id] {
                out[i].usage = p.usage
                out[i].personal = true
            }
        }
        for p in personal where !present.contains(p.summary.sourceID)
            && personalMatches(p.summary, queryWords: queryWords, prefixLast: prefixLast) {
            out.append(Candidate(summary: p.summary, niche: false, boost: 0, usage: p.usage, personal: true))
            present.insert(p.summary.sourceID)
        }
        return out
    }

    /// How far down the ranking a brand's plain product is looked for.
    static let plainProductWindow = 100

    /// A grocery product named with every query word and otherwise only its brand and `plainProductWords`
    /// ("Cheerios Cereal" for "cheerios"). A product that doesn't repeat its brand counts when it names a default
    /// flavor ("Crisps Original" by Pringles), but "Chips" by Doritos doesn't say which chips. Chain menus have no
    /// plain product.
    static func isPlainProduct(_ c: Candidate, queryWords: [String]) -> Bool {
        guard c.summary.kind == "branded" else { return false }
        let nameWords = tokens(c.summary.name)
        let brandTokens = Set(tokens(c.summary.brand ?? "") + tokens(c.brandAliases ?? ""))
        let inName = queryWords.allSatisfy { q in nameWords.contains { wordMatch(q, $0, isPrefix: false) > 0 } }
        let viaBrand = !defaultFlavorWords.isDisjoint(with: nameWords) && queryWords.allSatisfy { q in
            (nameWords + brandTokens).contains { wordMatch(q, $0, isPrefix: false) > 0 }
        }
        return (inName || viaBrand)
            && nameWords.allSatisfy { w in
                plainProductWords.contains(w) || brandTokens.contains(w)
                    || queryWords.contains { wordMatch($0, w, isPrefix: false) > 0 }
            }
    }

    /// A name's words, singular, in any order.
    static func nameKey(_ text: String) -> String {
        tokens(text).map(singular).sorted().joined(separator: " ")
    }

    /// When the query names a chain that also sells groceries ("taco bell taco", "chick fil a sauce"), its menu
    /// items that match every other query word take the places of that brand's rows, ahead of its grocery products
    /// (seasoning mix, bottled sauce). Groceries the menu doesn't match keep their place ("taco bell taco
    /// seasoning"), and so does a product named just what was typed that the menu lacks ("Arby's Sauce": the 2018
    /// menu has no sauce packets). Returns the new order as indices into `ranked`.
    static func chainFirst(_ ranked: [(candidate: Candidate, first: Bool)], queryWords: [String], prefixLast: Bool) -> [Int] {
        let order = Array(ranked.indices)
        let named = ranked.map { item -> Set<String>? in
            brandedKinds.contains(item.candidate.summary.kind) && !item.first
                ? chainWords(item.candidate, queryWords: queryWords) : nil
        }
        let chains = Set(order.compactMap { ranked[$0].candidate.summary.kind == "restaurant" ? named[$0] : nil })
        guard !chains.isEmpty else { return order }
        // The chain's grocery brands include ones named after a product of it ("Wendy's Frosty" for "wendys frosty").
        let group = order.filter { i in named[i].map { w in chains.contains { $0.isSubset(of: w) } } ?? false }
        let menuNames = Set(group.filter { ranked[$0].candidate.summary.kind == "restaurant" }
            .map { nameKey(ranked[$0].candidate.summary.name) })
        let queryKey = nameKey(queryWords.joined(separator: " "))
        let lead = group.filter { i in
            let c = ranked[i].candidate
            if c.summary.kind == "restaurant" { return matchesRest(c, queryWords: queryWords, prefixLast: prefixLast) }
            return nameKey(c.summary.name) == queryKey && !menuNames.contains(queryKey)
        }
        guard lead.contains(where: { ranked[$0].candidate.summary.kind == "restaurant" }),
              lead != Array(group.prefix(lead.count)) else { return order }
        let leadSet = Set(lead)
        var out = order
        for (slot, i) in zip(group, lead + group.filter { !leadSet.contains($0) }) {
            out[slot] = i
        }
        return out
    }

    /// When the query names a brand ("cheerios", "lays"), its plain product ("Cheerios Cereal", "Lay's Regular")
    /// takes the place of the brand's best-scored product. Only grocery products of a named brand trade places, so a
    /// brand never moves above a generic food or its own chain menu this way. Returns the new order as indices into
    /// `ranked`.
    static func plainProductFirst(_ ranked: [(candidate: Candidate, first: Bool)], queryWords: [String]) -> [Int] {
        var order = Array(ranked.indices)
        let named = order.prefix(plainProductWindow).filter {
            ranked[$0].candidate.summary.kind == "branded" && !ranked[$0].first
                && chainWords(ranked[$0].candidate, queryWords: queryWords) != nil
        }
        guard let top = named.first,
              let plain = named.first(where: { isPlainProduct(ranked[$0].candidate, queryWords: queryWords) }),
              plain != top else { return order }
        order.remove(at: plain)
        order.insert(plain, at: top)
        return order
    }

    static let companyWords: Set<String> = ["inc", "llc", "co", "company", "corp", "corporation", "the", "ltd", "foods",
                                            "brands"]

    /// Name words in any order, singular, plus the brand without company words: "Chunk Light Tuna in Water" by
    /// "Harris Teeter" and "Tuna in Water, Chunk Light" by "Harris-Teeter Inc." share a key.
    static func sameFoodKey(_ f: FoodSummary) -> String {
        tokens(f.name).map(singular).sorted().joined(separator: " ") + "|"
            + tokens(f.brand ?? "").filter { !companyWords.contains($0) }.joined()
    }

    /// kcal and macros per 100 g within 5% (or 1 unit) of each other.
    static func sameNumbers(_ a: FoodSummary, _ b: FoodSummary) -> Bool {
        zip([a.kcal, a.protein, a.carbs, a.fat], [b.kcal, b.protein, b.carbs, b.fat])
            .allSatisfy { abs($0 - $1) <= max(1.0, 0.05 * max($0, $1)) }
    }

    /// A product or chain item whose brand isn't typed, and that isn't one of "Your foods" listed first.
    static func unnamedBrand(_ c: Candidate, first: Bool, queryWords: [String]) -> Bool {
        brandedKinds.contains(c.summary.kind) && !first && chainWords(c, queryWords: queryWords) == nil
    }

    /// Lists at most `brandLimit` products and chain items whose brand isn't typed ahead of the rest; the others
    /// follow everything else. Applies unless the best result (past "Your foods") is itself one of them: "white
    /// rice" and "olive oil" open with a generic food, so store brands can't crowd it. Naming the brand ("minute rice", "chobani") lifts the limit for that brand, and a query that only
    /// products match well ("doritos") ranks as usual.
    static func limitBrands(_ ranked: [(candidate: Candidate, first: Bool)], queryWords: [String]) -> [Int] {
        let indices = Array(ranked.indices)
        guard let best = ranked.first(where: { !$0.first }),
              !unnamedBrand(best.candidate, first: false, queryWords: queryWords) else { return indices }
        var kept: [Int] = [], moved: [Int] = []
        var shown = 0
        for item in indices {
            if unnamedBrand(ranked[item].candidate, first: ranked[item].first, queryWords: queryWords) {
                if shown == brandLimit {
                    moved.append(item)
                    continue
                }
                shown += 1
            }
            kept.append(item)
        }
        return kept + moved
    }

    /// Ranks candidates (already in bm25 order), limits brands nobody typed (`limitBrands`), puts a named chain's
    /// menu before its groceries (`chainFirst`) and a named brand's plain product first (`plainProductFirst`), and drops duplicates: exact names, and the same product listed
    /// twice with the same numbers (`sameFoodKey`, `sameNumbers`). Up to `personalLimit` of your own foods whose
    /// names match every query word come first, marked `personal`: whole-word matches before partial ones (a
    /// logged "Egg" before a logged "Eggplant parmesan" while typing "egg"), then most used (favorites count as
    /// 1.0), then score.
    static func rank(_ candidates: [Candidate], queryWords: [String], prefixLast: Bool, limit: Int) -> [FoodSummary] {
        let total = Double(max(1, candidates.count - 1))
        var scored = candidates.enumerated().map { i, c in
            (score: score(c, queryWords: queryWords, prefixLast: prefixLast, bm25Position: 1 - Double(i) / total),
             index: i, candidate: c, first: false)
        }
        .sorted { $0.score != $1.score ? $0.score > $1.score : $0.index < $1.index }

        // "Your foods": a logged Chick-fil-A sandwich belongs above generic sandwiches for "chicken sandwich",
        // which no score boost can promise against the chain penalty and head-noun rules.
        let mine = scored.indices.compactMap { i -> (index: Int, quality: Double)? in
            guard scored[i].candidate.personal,
                  let q = personalMatchQuality(scored[i].candidate.summary, queryWords: queryWords, prefixLast: prefixLast)
            else { return nil }
            return (i, q)
        }
        .sorted { a, b in
            let (ua, ub) = (scored[a.index].candidate.usage, scored[b.index].candidate.usage)
            if a.quality != b.quality { return a.quality > b.quality }
            if ua != ub { return ua > ub }
            return a.index < b.index  // already in score order
        }
        .prefix(personalLimit).map(\.index)
        for i in mine { scored[i].first = true }
        var ordered = mine.map { scored[$0] } + scored.filter { !$0.first }
        ordered = limitBrands(ordered.map { ($0.candidate, $0.first) }, queryWords: queryWords).map { ordered[$0] }
        ordered = chainFirst(ordered.map { ($0.candidate, $0.first) }, queryWords: queryWords, prefixLast: prefixLast)
            .map { ordered[$0] }
        ordered = plainProductFirst(ordered.map { ($0.candidate, $0.first) }, queryWords: queryWords).map { ordered[$0] }

        var results: [FoodSummary] = []
        var seen = Set<String>()
        var shown: [String: [FoodSummary]] = [:]
        for item in ordered {
            let key = item.candidate.summary.name.lowercased() + "|" + (item.candidate.summary.brand ?? "")
            guard !seen.contains(key) else { continue }  // USDA has a few exact-duplicate names
            // The same product listed twice by the grocery data ("Diced Tomatoes" by "Fresh & Easy" and by
            // "Fresh&Easy", same numbers): show the best-scored one.
            let foodKey = sameFoodKey(item.candidate.summary)
            guard !(shown[foodKey] ?? []).contains(where: { sameNumbers($0, item.candidate.summary) }) else { continue }
            seen.insert(key)
            shown[foodKey, default: []].append(item.candidate.summary)
            var summary = item.candidate.summary
            summary.score = item.score
            summary.personal = item.first
            results.append(summary)
            if results.count == limit { break }
        }
        return results
    }
}
