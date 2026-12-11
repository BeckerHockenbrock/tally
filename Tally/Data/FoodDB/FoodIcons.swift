import Foundation

/// Which black-and-white icon a food gets, from its name and category. The rules are the bundled
/// food_icon_words.tsv and food_icon_categories.tsv, and the steps are the same as scripts/food_icons.py
/// (which checks them and reports coverage), so both agree on scripts/data/icon_golden.tsv:
///
/// 1. The name, lowercased, accents and apostrophes dropped, "&" read as "and", "(...)" dropped, and anything that
///    isn't a letter, digit or comma read as a space. Split at commas into parts, each cut at a word like "with".
/// 2. The first part with a phrase in the word table wins. Inside it, the phrase ending furthest right wins, then the
///    longest. A word matches a phrase word as written, without a final "s" or "es", or with "ies" read as "y".
/// 3. Else the category's icon. Else `chain` for restaurant items (drawn as the chain's initial), else `food`.
///
/// Keys are asset names: `Image("food.\(key)")` (Assets.xcassets/FoodIcons, built by scripts/fetch_food_icons.py).
enum FoodIcons {
    static let food = "food"
    static let chain = "chain"
    static let quick = "quick"

    struct Phrase: Sendable {
        let words: [String]
        let icon: String
    }

    struct Rules: Sendable {
        /// Phrases by their last word, in table order.
        let byLastWord: [String: [Phrase]]
        let categories: [String: String]
    }

    static let rules: Rules = {
        func read(_ name: String) -> String {
            guard let url = Bundle.main.url(forResource: name, withExtension: "tsv"),
                  let text = try? String(contentsOf: url, encoding: .utf8) else { return "" }
            return text
        }
        return parse(words: read("food_icon_words"), categories: read("food_icon_categories"))
    }()

    static func parse(words: String, categories: String) -> Rules {
        var byLastWord: [String: [Phrase]] = [:]
        var seen = Set<[String]>()
        for (icon, listed) in rows(words) {
            for raw in listed.split(separator: ",") {
                let phraseWords = normalize(String(raw)).split(whereSeparator: { $0 == " " || $0 == "," }).map(String.init)
                guard let last = phraseWords.last, seen.insert(phraseWords).inserted else { continue }
                byLastWord[last, default: []].append(Phrase(words: phraseWords, icon: icon))
            }
        }
        var categoryIcons: [String: String] = [:]
        for (category, icon) in rows(categories) where categoryIcons[category] == nil {
            categoryIcons[category] = icon
        }
        return Rules(byLastWord: byLastWord, categories: categoryIcons)
    }

    /// The icon key for a food. `restaurant`: a chain item, which falls back to the chain's initial.
    static func key(name: String, category: String?, restaurant: Bool, rules: Rules = rules) -> String {
        for words in parts(name) {
            if let icon = match(words, rules) { return icon }
        }
        if let category, let icon = rules.categories[category] { return icon }
        return restaurant ? chain : food
    }

    // MARK: Matching

    /// A part of the name stops at these: what follows says how it's served, not what it is.
    static let stopWords: Set<String> = ["with", "w", "without", "in", "on", "for", "from", "topped", "made",
                                         "prepared", "served", "plus"]

    static func normalize(_ text: String) -> String {
        var s = text.lowercased().folding(options: .diacriticInsensitive, locale: nil)
        s = s.replacing(/\([^)]*\)/, with: " ")
        s = s.replacingOccurrences(of: "&", with: " and ")
            .replacingOccurrences(of: "'", with: "")
            .replacingOccurrences(of: "\u{2019}", with: "")
        return String(s.unicodeScalars.map { c -> Character in
            ("a"..."z").contains(c) || ("0"..."9").contains(c) || c == "," ? Character(c) : " "
        })
    }

    /// The name's comma parts as words, each cut at its first stop word; empty parts left out.
    static func parts(_ name: String) -> [[String]] {
        normalize(name).split(separator: ",", omittingEmptySubsequences: false).compactMap { part in
            var words: [String] = []
            for w in part.split(separator: " ") {
                if stopWords.contains(String(w)) { break }
                words.append(String(w))
            }
            return words.isEmpty ? nil : words
        }
    }

    /// The ways a name's word can match a phrase word, sorted (the order ties are broken in).
    static func forms(_ word: String) -> [String] {
        var out: Set<String> = [word]
        if word.count > 3, word.hasSuffix("ies") { out.insert(String(word.dropLast(3)) + "y") }
        if word.count > 3, word.hasSuffix("es") { out.insert(String(word.dropLast(2))) }
        if word.count > 2, word.hasSuffix("s"), !word.hasSuffix("ss") { out.insert(String(word.dropLast())) }
        return out.sorted()
    }

    private static func match(_ words: [String], _ rules: Rules) -> String? {
        let wordForms = words.map(forms)
        for end in stride(from: words.count, to: 0, by: -1) {
            var best: Phrase?
            for form in wordForms[end - 1] {
                for phrase in rules.byLastWord[form] ?? [] {
                    let n = phrase.words.count
                    guard n <= end, n > (best?.words.count ?? 0) else { continue }
                    if (0..<(n - 1)).allSatisfy({ wordForms[end - n + $0].contains(phrase.words[$0]) }) {
                        best = phrase
                    }
                }
            }
            if let best { return best.icon }
        }
        return nil
    }

    private static func rows(_ text: String) -> [(String, String)] {
        text.split(separator: "\n").compactMap { line in
            guard !line.hasPrefix("#") else { return nil }
            let columns = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard columns.count == 2 else { return nil }
            let a = columns[0].trimmingCharacters(in: .whitespaces), b = columns[1].trimmingCharacters(in: .whitespaces)
            return a.isEmpty || b.isEmpty ? nil : (a, b)
        }
    }

    /// Chain items: MenuStat's and the chains' own current menus.
    static func isRestaurant(sourceID: String?) -> Bool {
        guard let sourceID else { return false }
        return sourceID.hasPrefix("menustat:") || sourceID.hasPrefix("chain:")
    }
}

extension FoodSummary {
    var icon: String { FoodIcons.key(name: name, category: category, restaurant: kind == "restaurant") }
}

extension LogEntry {
    var icon: String {
        if isQuickAdd { return FoodIcons.quick }
        return FoodIcons.key(name: name, category: foodCategory,
                             restaurant: FoodIcons.isRestaurant(sourceID: foodSourceID))
    }
}

extension SavedMeal.Item {
    var icon: String {
        if isQuickAdd { return FoodIcons.quick }
        return FoodIcons.key(name: name, category: category, restaurant: FoodIcons.isRestaurant(sourceID: foodSourceID))
    }
}
