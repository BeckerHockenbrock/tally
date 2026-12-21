import Foundation

/// One food as someone said it: "2 slices of toast" → quantity 2, unit "slice", name "toast".
struct SpokenItem: Equatable, Sendable {
    var name: String
    var quantity: Double?
    var unit: String?
    /// The restaurant or store it came from, when said.
    var place: SpokenPlace? = nil
    /// The name with "double" or "triple" in front, when that may be part of it: "double egg", "triple cheeseburger".
    var phrase: String? = nil
    /// What comes with it that they didn't have: "hashbrowns".
    var without: [String] = []
}

/// A sentence about a meal, split into foods: "I had two eggs and toast with butter for breakfast".
struct SpokenMeal: Equatable, Sendable {
    /// Foods in the order said. Words joined by "and" or "with" are kept together in `groups` too, so
    /// "mac and cheese" can be looked up whole before it's split.
    var groups: [[SpokenItem]]
    var meal: Meal?

    var items: [SpokenItem] { groups.flatMap { $0 } }
}

/// Splits what someone said into foods, amounts and a meal, with plain rules. Apple Intelligence does the same
/// when it's available (`MealUnderstanding`); these rules are the fallback and handle everyday sentences.
enum MealParser {
    static let numberWords: [String: Double] = [
        "a": 1, "an": 1, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8,
        "nine": 9, "ten": 10, "eleven": 11, "twelve": 12, "half": 0.5, "dozen": 12, "couple": 2, "few": 3,
        "quarter": 0.25, "single": 1, "double": 2, "triple": 3,
    ]

    /// Units, as said → the word a portion label uses.
    static let units: [String: String] = [
        "cup": "cup", "cups": "cup", "slice": "slice", "slices": "slice", "piece": "piece", "pieces": "piece",
        "g": "g", "gram": "g", "grams": "g", "gs": "g", "oz": "oz", "ounce": "oz", "ounces": "oz",
        "tbsp": "tbsp", "tablespoon": "tbsp", "tablespoons": "tbsp", "tsp": "tsp", "teaspoon": "tsp",
        "teaspoons": "tsp", "scoop": "scoop", "scoops": "scoop", "bowl": "bowl", "bowls": "bowl",
        "glass": "glass", "glasses": "glass", "can": "can", "cans": "can", "bottle": "bottle", "bottles": "bottle",
        "serving": "serving", "servings": "serving", "large": "large", "medium": "medium", "small": "small",
        "ml": "ml", "milliliters": "ml", "millilitres": "ml", "pound": "lb", "pounds": "lb", "lb": "lb", "lbs": "lb",
        "kg": "kg", "kilo": "kg", "kilos": "kg", "handful": "handful", "handfuls": "handful", "bar": "bar",
        "bars": "bar", "packet": "packet", "packets": "packet", "stick": "stick", "sticks": "stick",
        "pat": "pat", "pats": "pat", "fl": "fl oz", "shot": "shot", "shots": "shot", "mug": "cup", "mugs": "cup",
    ]

    /// How sentences start ("I had", "log") and end ("today", "in Tally"); none of it is food.
    static let leading = [
        "i just had", "i just ate", "i've just had", "i have had", "i've had", "i had", "i ate", "i'm having",
        "i am having", "i'm eating", "i drank", "i just drank", "just had", "just ate", "please log", "please add",
        "log", "add", "track", "record", "had", "ate", "drank", "for", "eating", "having",
        "i got", "i ordered", "we had", "we got", "we ordered", "we ate", "got", "ordered", "and", "then",
    ]
    static let trailing = ["just now", "today", "this morning", "this afternoon", "this evening", "tonight",
                           "into tally", "in tally", "to tally", "on tally", "please", "earlier", "then", "and", "but",
                           "on it", "on them", "on that", "on top", "on top of it", "on the side", "on the top"]

    static func parse(_ text: String) -> SpokenMeal {
        var s = " " + normalize(text) + " "
        var meal: Meal?
        // "for breakfast", "to my lunch", "as a snack", and a meal said first: "breakfast: eggs"
        let mealPattern = #"\s(?:for|at|to|as|with|in)\s(?:my\s|a\s|the\s)?(breakfast|lunch|dinner|supper|snacks?)\s"#
        if let r = s.range(of: mealPattern, options: .regularExpression) {
            meal = mealWord(String(s[r]))
            s.replaceSubrange(r, with: " ")
        } else if let r = s.range(of: #"^\s(breakfast|lunch|dinner|supper|snacks?)\s(?:was\s|is\s)?"#, options: .regularExpression) {
            meal = mealWord(String(s[r]))
            s.replaceSubrange(r, with: " ")
        }
        let groups = PlaceParser.segments(halves(s)).flatMap { segment in
            foods(trimEdges(segment.text)).map { group in
                group.map { item in
                    var item = item
                    item.place = segment.place
                    return item
                }
            }
        }
        return SpokenMeal(groups: groups, meal: meal)
    }

    /// Splits "eggs and toast, coffee" into groups of foods.
    private static func foods(_ s: String) -> [[SpokenItem]] {
        let groups = markLeftOut(s).components(separatedBy: ",")
            .map { group in
                group.components(separatedBy: " and ")
                    .flatMap { $0.components(separatedBy: " with ") }
                    .flatMap { $0.components(separatedBy: " plus ") }
                    .flatMap { $0.components(separatedBy: " then ") }
                    .compactMap { item(trimEdges($0)) }
            }
        // "A double egg, no hash browns": what was left out belongs to the food before it.
        var out: [[SpokenItem]] = []
        for group in groups {
            var kept: [SpokenItem] = []
            for item in group {
                if !item.name.isEmpty {
                    kept.append(item)
                } else if !kept.isEmpty {
                    kept[kept.count - 1].without += item.without
                } else if let last = out.indices.last {
                    out[last][out[last].count - 1].without += item.without
                }
            }
            if !kept.isEmpty { out.append(kept) }
        }
        return out
    }

    private static let leftOut = try? NSRegularExpression(pattern:
        #"(?:^|\s)(?:but\s)?(?:(?:i\s)?(?:didn't|didnt|did not) (?:eat|drink|have|get|want|touch)|without|minus|hold|skipped|except(?: for)?|no)\s(?:the\s|any\s|my\s|its\s)*(?!(?:sugar|added|fat|salt|pulp|calorie|carb|bake)\b)((?:(?!(?:and|with|but|plus|then|or|i)\b)[^\s,]+)(?:\s(?!(?:and|with|but|plus|then|or|i|just|only)\b)[^\s,]+){0,2})"#)

    /// Marks what they say they didn't have, so it isn't taken for food: "but i didn't eat the hash browns" → "~hash_browns".
    private static func markLeftOut(_ s: String) -> String {
        guard let leftOut else { return s }
        var s = s
        for m in leftOut.matches(in: s, range: NSRange(s.startIndex..., in: s)).reversed() {
            guard let all = Range(m.range, in: s), let food = Range(m.range(at: 1), in: s) else { continue }
            s.replaceSubrange(all, with: " ~" + s[food].replacingOccurrences(of: " ", with: "_") + " ")
        }
        return s
    }

    /// One food: amount, unit and name. nil when nothing is left of it.
    static func item(_ text: String) -> SpokenItem? {
        var words = text.split(separator: " ").map(String.init)
        let without = words.filter { $0.hasPrefix("~") }.map { $0.dropFirst().replacingOccurrences(of: "_", with: " ") }
        if !without.isEmpty {
            words = trimEdges(words.filter { !$0.hasPrefix("~") }.joined(separator: " ")).split(separator: " ").map(String.init)
            if words.isEmpty { return SpokenItem(name: "", without: without) }
        }
        // "a side of two pancakes"
        let start = words.prefix { ["a", "an", "one", "some", "the", "my", "and", "also"].contains($0) }.count
        if words.count > start + 2, ["side", "order", "plate", "helping"].contains(words[start]), words[start + 1] == "of" {
            words.removeFirst(start + 2)
        }
        // "a stack of 3 pancakes", however the first part is spelled
        if let of = words.prefix(4).firstIndex(of: "of"), of > 0, of + 2 < words.count, words[of + 1] != "a", words[of + 1] != "an",
           number(words[of + 1]) != nil, !words[..<of].contains(where: { units[$0] != nil }) { words.removeFirst(of + 1) }
        while let first = words.first, ["and", "some", "of", "my", "the", "also"].contains(first) { words.removeFirst() }
        guard !words.isEmpty else { return nil }

        var quantity: Double?
        var phrase: String?
        if let n = number(words[0]) {
            quantity = n
            if words.count > 1, ["single", "double", "triple"].contains(words[0]) { phrase = words.joined(separator: " ") }
            words.removeFirst()
            // "a couple of", "a few", "a dozen", "a half"
            if let next = words.first, ["couple", "few", "dozen", "half"].contains(next) {
                quantity = n == 1 ? numberWords[next] : (next == "half" ? n + 0.5 : n * numberWords[next]!)
                words.removeFirst()
            }
            // "half a bagel"
            if quantity == 0.5, let next = words.first, next == "a" || next == "an" { words.removeFirst() }
            if words.count > 1, words.first == "of" { words.removeFirst() }
        }
        // "100g" said as one word
        if let first = words.first, let r = first.range(of: #"^\d+(\.\d+)?"#, options: .regularExpression),
           r.upperBound < first.endIndex, units[String(first[r.upperBound...])] != nil {
            quantity = Double(first[r])
            words[0] = String(first[r.upperBound...])
        }
        var unit: String?
        if words.count > 1, let first = words.first, let u = units[first] {
            unit = u
            words.removeFirst()
            if u == "fl oz", words.first == "oz" || words.first == "ounces" || words.first == "ounce" { words.removeFirst() }
        }
        while let first = words.first, ["of", "a", "an", "some"].contains(first) { words.removeFirst() }
        let name = words.joined(separator: " ")
        guard !name.isEmpty else { return nil }
        return SpokenItem(name: name, quantity: quantity, unit: unit, phrase: unit == nil ? phrase : nil, without: without)
    }

    /// "one and a half cups" → "1.5 cups", before "and" splits foods.
    static func halves(_ text: String) -> String {
        var words = text.split(separator: " ").map(String.init)
        var i = 0
        while i + 3 < words.count {
            if let n = number(words[i]), words[i] != "a", words[i] != "an",
               words[i + 1] == "and", words[i + 2] == "a", words[i + 3] == "half" {
                words.replaceSubrange(i...(i + 3), with: [String(n + 0.5)])
            }
            i += 1
        }
        return words.joined(separator: " ")
    }

    static func number(_ word: String) -> Double? {
        if let n = Double(word) { return n }
        if word == "½" { return 0.5 }
        if word.contains("/"), case let parts = word.split(separator: "/"), parts.count == 2,
           let a = Double(parts[0]), let b = Double(parts[1]), b > 0 { return a / b }
        return numberWords[word]
    }

    static func normalize(_ text: String) -> String {
        var s = text.lowercased()
            .replacingOccurrences(of: "@", with: " at ")
            .replacingOccurrences(of: "&", with: " and ")
            .replacingOccurrences(of: "’", with: "'")
            .replacingOccurrences(of: ";", with: ",")
        s = s.replacingOccurrences(of: #"[.!?:]+(\s|$)"#, with: ", ", options: .regularExpression)
        s = s.replacingOccurrences(of: #"[^a-z0-9'%½/.,\s-]"#, with: " ", options: .regularExpression)
        return s.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    static func trimEdges(_ text: String) -> String {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines.union(.init(charactersIn: ",")))
        var changed = true
        while changed {
            changed = false
            for p in leading where s == p || s.hasPrefix(p + " ") {
                s = String(s.dropFirst(p.count)).trimmingCharacters(in: .whitespaces)
                changed = true
            }
            for p in trailing where s == p || s.hasSuffix(" " + p) {
                s = String(s.dropLast(p.count)).trimmingCharacters(in: .whitespaces)
                changed = true
            }
        }
        return s
    }

    private static func mealWord(_ text: String) -> Meal? {
        if text.contains("breakfast") { return .breakfast }
        if text.contains("lunch") { return .lunch }
        if text.contains("dinner") || text.contains("supper") { return .dinner }
        if text.contains("snack") { return .snacks }
        return nil
    }
}

/// Turns a spoken amount into one of the food's portions.
enum SpokenAmount {
    /// - grams and ounces (and ml, lb, kg) by weight;
    /// - another unit by the food's portion that names it ("cup" → "1/2 cup" ×2, "large" → "1 large");
    /// - a number alone counts the food's first portion ("2 eggs" → 2 × "1 large");
    /// - nothing at all is last time's amount (`last`), else one first portion.
    static func resolve(_ food: FoodDetail, quantity: Double?, unit: String?,
                        last: (quantity: Double, unit: String)? = nil) -> (quantity: Double, portion: Portion) {
        let q = quantity.flatMap { $0 > 0 ? $0 : nil }
        if let unit {
            let weights: [String: Double] = ["g": 1, "ml": 1, "oz": 28.3495, "lb": 453.592, "kg": 1000]
            if let perUnit = weights[unit] {
                let grams = (q ?? 1) * perUnit
                if food.portions.contains(.gram) {
                    return unit == "oz" && food.portions.contains(.ounce) ? (q ?? 1, .ounce) : ((grams * 10).rounded() / 10, .gram)
                }
            } else if let (portion, size) = portion(named: unit, in: food) {
                return ((q ?? 1) / size, portion)
            }
        }
        if q == nil, let last, let match = food.portions.first(where: { $0.label == last.unit }) {
            return (last.quantity, match)
        }
        if let first = food.portions.first, first != .gram, first != .ounce {
            // "8 nuggets" of a food whose portion is "8 nuggets" is one of it, not eight.
            if let q, unit == nil, let count = pieces(first, of: food.summary.name) { return (q / count, first) }
            // "2 pancakes" of a food listed by the ounce: its own piece ("1 pancake") when it has one.
            if first.label.lowercased().hasPrefix("1 oz"), let word = FoodSearch.tokens(food.summary.name).first,
               let (portion, size) = portion(named: FoodSearch.singular(word), in: food) {
                return ((q ?? 1) / size, portion)
            }
            return (q ?? 1, first)
        }
        // Nothing but weights: a number alone is servings of 100 g.
        return ((q ?? 1) * 100, .gram)
    }

    /// How many pieces a portion counts: 8 for "8 nuggets", 3 for "3 pieces". nil for "4 oz" or "1 large".
    static func pieces(_ portion: Portion, of name: String) -> Double? {
        let words = portion.label.lowercased().split(separator: " ").map(String.init)
        guard words.count >= 2, let n = Double(words[0]), n > 1 else { return nil }
        let word = FoodSearch.singular(words[1])
        let counted: Set<String> = ["piece", "each", "count", "slice", "strip", "wing", "link", "stick"]
        return counted.contains(word) || FoodSearch.tokens(name).map(FoodSearch.singular).contains(word) ? n : nil
    }

    /// The food's portion whose unit is `unit`, and how many units it is ("1/2 cup" → 0.5). "slice" is "1 slice" when
    /// there is one, else a regular one ("1 medium slice"), else any; a crustless or snack-size slice comes last.
    static func portion(named unit: String, in food: FoodDetail) -> (Portion, Double)? {
        var best: (portion: Portion, size: Double, rank: Int)?
        for p in food.portions where p != .gram && p != .ounce {
            let label = p.label.lowercased()
            let words = label.split(separator: " ").map(String.init)
            guard !words.isEmpty else { continue }
            let size = MealParser.number(words[0])
            let rest = (size == nil ? words : Array(words.dropFirst())).joined(separator: " ")
            // What's counted, without the details: "medium slice" of "1 medium slice (yield after cooking)".
            let head = rest.prefix { !"(,".contains($0) }.split(whereSeparator: { " /".contains($0) }).map(String.init)
            guard let first = head.first else { continue }
            // "1 piece/slice" is either.
            let either = rest.split(separator: " ").first.map { $0.split(separator: "/").map(String.init) } ?? []
            let rank: Int
            if names(first, unit) || either.contains(where: { names($0, unit) }) {
                rank = ["not eaten", "snack"].contains(where: label.contains) ? 3 : 0
            } else if size != nil, MealParser.units[first].map(sizes.contains) ?? true, head.contains(where: { names($0, unit) }) {
                rank = head.contains("medium") || head.contains("regular") ? 1 : 2
            } else {
                continue
            }
            if rank < best?.rank ?? .max { best = (p, size ?? 1, rank) }
        }
        return best.map { ($0.portion, $0.size) }
    }

    private static let sizes: Set<String> = ["large", "medium", "small"]

    private static func names(_ word: String, _ unit: String) -> Bool {
        let word = word.trimmingCharacters(in: .punctuationCharacters)
        return word == unit || MealParser.units[word] == unit || FoodSearch.singular(word) == unit
    }
}
