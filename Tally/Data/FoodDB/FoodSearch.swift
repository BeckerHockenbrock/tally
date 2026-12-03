import Foundation

/// Swift port of scripts/foodsearch.py. Keep the two identical: both run scripts/data/search_golden.tsv.
enum FoodSearch {
    static let candidateLimit = 2000
    static let sourcePrior: [String: Double] = ["fndds": 1.0, "foundation": 0.4, "sr": 0.0]
    static let nicheWords: Set<String> = ["baby", "babyfood", "infant", "formula", "toddler"]
    static let substituteWords: Set<String> = ["meatless", "imitation", "substitute", "vegetarian", "vegan", "replacement"]

    /// Candidate row as read from SQLite, before scoring.
    struct Candidate: Sendable {
        var summary: FoodSummary
        let niche: Bool
        let boost: Double
    }

    /// Lowercased ASCII runs of [a-z0-9%]; apostrophes are dropped first ("McDonald's" → "mcdonalds").
    static func tokens(_ text: String) -> [String] {
        var out: [String] = []
        var current = ""
        for ch in text.lowercased() where ch != "'" {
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

    /// 1.0 for the same word (ignoring plurals), 0.6 for a prefix of the word being typed, else 0.
    static func wordMatch(_ q: String, _ word: String, isPrefix: Bool) -> Double {
        if singular(word) == singular(q) { return 1.0 }
        if isPrefix, word.hasPrefix(q) { return 0.6 }
        return 0.0
    }

    static func score(_ c: Candidate, queryWords: [String], prefixLast: Bool, bm25Position: Double) -> Double {
        let name = c.summary.name
        let nameWords = tokens(name)
        guard !nameWords.isEmpty else { return -100 }
        let n = queryWords.count
        let isPrefix = (0..<n).map { prefixLast && $0 == n - 1 }
        var matched = 0.0
        for (i, q) in queryWords.enumerated() {
            matched += nameWords.map { wordMatch(q, $0, isPrefix: isPrefix[i]) }.max() ?? 0
        }
        var s = 3.0 * matched / Double(n)

        // Head noun: the first word of the name ("Egg, whole" beats "Eggnog" and "Noodles, egg").
        let first = nameWords[0]
        var head = wordMatch(queryWords[0], first, isPrefix: isPrefix[0])
        if head == 0 {
            head = 0.5 * (queryWords.enumerated().map { wordMatch($1, first, isPrefix: isPrefix[$0]) }.max() ?? 0)
        }
        s += 3.0 * head

        // The name's first segment is exactly the query: "Banana, raw" beats "Banana split".
        let firstSegment = String(name.split(separator: ",", omittingEmptySubsequences: false).first ?? "")
        if tokens(firstSegment).map(singular) == queryWords.map(singular) { s += 2.0 }

        // The plain form of a food: "Pear, raw" beats "Pear, dried".
        let segments = name.split(separator: ",", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        if segments.count == 2, segments[1] == "raw" || segments[1] == "cooked" { s += 0.6 }

        // Shorter, more generic names first.
        s -= 0.15 * Double(max(0, nameWords.count - n))
        s += sourcePrior[c.summary.source] ?? 0
        s += c.boost

        // Baby food, odd cuts: buried for one-word queries, fine once you're specific.
        if c.niche, n == 1, nicheWords.isDisjoint(with: queryWords) { s -= 6.0 }
        // "Chicken, meatless" only when you ask for a substitute.
        if !substituteWords.isDisjoint(with: nameWords), substituteWords.isDisjoint(with: queryWords) { s -= 1.5 }
        if c.summary.kind == "restaurant" {
            // Only boost a chain when its whole name is typed ("burger king", not "burger").
            let brand = tokens(c.summary.brand ?? "").filter { $0 != "s" && $0 != "the" }
            if !brand.isEmpty, brand.allSatisfy({ b in queryWords.contains { wordMatch($0, b, isPrefix: false) > 0 } }) {
                s += 3.0
            } else {
                s -= 3.0
            }
        }

        s += 1.0 * bm25Position  // 1.0 for FTS's best match, ~0 for its worst candidate
        return s
    }

    /// Ranks candidates (already in bm25 order) and drops exact-duplicate names.
    static func rank(_ candidates: [Candidate], queryWords: [String], prefixLast: Bool, limit: Int) -> [FoodSummary] {
        let total = Double(max(1, candidates.count - 1))
        let scored = candidates.enumerated().map { i, c in
            (score: score(c, queryWords: queryWords, prefixLast: prefixLast, bm25Position: 1 - Double(i) / total),
             index: i, candidate: c)
        }
        .sorted { $0.score != $1.score ? $0.score > $1.score : $0.index < $1.index }

        var results: [FoodSummary] = []
        var seen = Set<String>()
        for item in scored {
            let key = item.candidate.summary.name.lowercased() + "|" + (item.candidate.summary.brand ?? "")
            guard seen.insert(key).inserted else { continue }
            var summary = item.candidate.summary
            summary.score = item.score
            results.append(summary)
            if results.count == limit { break }
        }
        return results
    }
}
