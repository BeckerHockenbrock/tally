import Foundation

/// One food as someone said it: "2 slices of toast" → quantity 2, unit "slice", name "toast".
struct SpokenItem: Equatable, Sendable {
    var name: String
    var quantity: Double?
    var unit: String?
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
        "quarter": 0.25, "single": 1, "double": 2,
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
    ]
    static let trailing = ["just now", "today", "this morning", "this afternoon", "this evening", "tonight",
                           "in tally", "to tally", "on tally", "please", "earlier"]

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
        s = trimEdges(halves(s))

        let groups = s.components(separatedBy: ",")
            .map { group in
                group.components(separatedBy: " and ")
                    .flatMap { $0.components(separatedBy: " with ") }
                    .flatMap { $0.components(separatedBy: " plus ") }
                    .flatMap { $0.components(separatedBy: " then ") }
                    .compactMap { item(trimEdges($0)) }
            }
            .filter { !$0.isEmpty }
        return SpokenMeal(groups: groups, meal: meal)
    }

    /// One food: amount, unit and name. nil when nothing is left of it.
    static func item(_ text: String) -> SpokenItem? {
        var words = text.split(separator: " ").map(String.init)
        while let first = words.first, ["and", "some", "of", "my", "the", "also"].contains(first) { words.removeFirst() }
        guard !words.isEmpty else { return nil }

        var quantity: Double?
        if let n = number(words[0]) {
            quantity = n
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
        return SpokenItem(name: name, quantity: quantity, unit: unit)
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
            .replacingOccurrences(of: "&", with: " and ")
            .replacingOccurrences(of: "’", with: "'")
            .replacingOccurrences(of: ";", with: ",")
        s = s.replacingOccurrences(of: #"[.!?:]+(\s|$)"#, with: ", ", options: .regularExpression)
        s = s.replacingOccurrences(of: #"[^a-z0-9'%½/.,\s-]"#, with: " ", options: .regularExpression)
        return s.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func trimEdges(_ text: String) -> String {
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
        if let first = food.portions.first, first != .gram, first != .ounce { return (q ?? 1, first) }
        // Nothing but weights: a number alone is servings of 100 g.
        return ((q ?? 1) * 100, .gram)
    }

    /// The food's portion whose unit is `unit`, and how many units it is ("1/2 cup" → 0.5).
    static func portion(named unit: String, in food: FoodDetail) -> (Portion, Double)? {
        for p in food.portions where p != .gram && p != .ounce {
            let words = p.label.lowercased().split(separator: " ").map(String.init)
            guard !words.isEmpty else { continue }
            let size = MealParser.number(words[0])
            let rest = size == nil ? words : Array(words.dropFirst())
            guard let first = rest.first else { continue }
            let word = first.trimmingCharacters(in: .punctuationCharacters)
            if word == unit || MealParser.units[word] == unit || (word.hasSuffix("s") && String(word.dropLast()) == unit) {
                return (p, size ?? 1)
            }
        }
        return nil
    }
}
