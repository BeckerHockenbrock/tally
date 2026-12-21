import Foundation

/// What a message in the Coach does to the answer before it: "that's wrong, it's a double egger", "I also had a coffee",
/// "no syrup".
enum MealFollowUp: Equatable {
    /// A meal of its own.
    case new(String)
    /// These foods in place of the ones they correct.
    case replace(String)
    case add(String)
    case remove([String])
    /// Wrong, without saying what's right.
    case complaint

    static func read(_ text: String) -> MealFollowUp {
        var s = MealParser.normalize(text).trimmingCharacters(in: CharacterSet(charactersIn: " ,"))
        if let foods = removal(s) { return .remove(foods) }

        let objection = #"^(?:(?:no|nope|nah|wrong|incorrect|actually|sorry|oops|wait|hmm|not quite)(?:,\s*|\s+|$)|(?:that's|thats|that is|that was|this is|it's|its|you're|you are|you got (?:it|that|this))\s+(?:(?:just|so|all|totally|completely|still|really)\s+)*(?:wrong|incorrect|not right|not it|not correct|not what i (?:had|ate|said|meant|ordered))(?:,\s*|\s+|$))"#
        let restated = #"^(?:but\s+|and\s+)?(?:(?:i (?:meant|mean|said|actually had|actually ate|actually got))|(?:it|that) (?:was|is|should be|should've been)|it's|its|that's|should be|make (?:it|that)|change (?:it|that) to|it's called)\s+(?:actually\s+|supposed to be\s+|called\s+)?"#
        var corrected = false
        for pattern in [objection, objection, objection, restated] {
            guard let r = s.range(of: pattern, options: .regularExpression) else { continue }
            s = String(s[r.upperBound...]).trimmingCharacters(in: CharacterSet(charactersIn: " ,"))
            corrected = true
            if let foods = removal(s) { return .remove(foods) }
        }
        if let r = s.range(of: #"^(?:oh\s+|and\s+|i\s+)*(?:(?:also|plus|add|forgot|and)\b\s*)(?:(?:had|ate|got|the|about the)\s+)*"#, options: .regularExpression),
           r.upperBound < s.endIndex {
            return .add(String(s[r.upperBound...]))
        }
        guard corrected else { return .new(text) }
        return s.isEmpty ? .complaint : .replace(s)
    }

    /// "I didn't eat the pancakes", "remove the syrup", "no syrup" → what to take out.
    private static func removal(_ s: String) -> [String]? {
        let pattern = #"^(?:but\s+|and\s+|also\s+)*(?:(?:i\s+)?(?:didn't|didnt|did not) (?:eat|have|get|order)|remove|delete|take (?:off|out|away)|without|minus|no)\s+(?:the\s+|any\s+|my\s+)*(?!(?:it|its|it's|that|that's|thats|i|this|not|wait|sorry|a|an)\b)([^,]+)$"#
        guard let r = s.range(of: pattern, options: .regularExpression), r.upperBound == s.endIndex,
              let regex = try? NSRegularExpression(pattern: pattern),
              let m = regex.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)), let foods = Range(m.range(at: 1), in: s)
        else { return nil }
        let rest = String(s[foods])
        // "No syrup, it's …" and "no syrup but a coffee" say more than that.
        guard rest.range(of: #"\b(?:but|had|ate|it's|from|at)\b"#, options: .regularExpression) == nil else { return nil }
        return rest.replacingOccurrences(of: #"\s(?:and|or)\s(?:the\s)?"#, with: "|", options: .regularExpression)
            .components(separatedBy: "|").filter { !$0.isEmpty }
    }

    /// Whether two foods as said are likely the same one: "egg" and "double egger", "pancakes" and "3 pancakes".
    static func isSame(_ a: String, _ b: String) -> Bool {
        let a = NutritionTable.canonical(a).filter { Double($0) == nil }, b = NutritionTable.canonical(b).filter { Double($0) == nil }
        return a.contains { word in b.contains { NutritionTable.likeness(word, $0) > 0 } }
    }
}
