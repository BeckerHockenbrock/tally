import Foundation

/// The numbers a restaurant publishes itself, read from the text of its nutrition guide (a PDF or a web page).
enum NutritionTable {
    struct Row: Sendable, Equatable {
        /// "Two-Egger", "Pancakes"
        var name: String
        /// The rest of what the guide says it is: "eggs & hashbrowns", "two".
        var about = ""
        var kcal, protein, carbs, fat: Double
        var saturatedFat, cholesterol, sodium, fiber, sugar: Double?
        /// What you pick with it, which is listed separately: "toast" (white, wheat, sourdough).
        var choices: [Choice] = []

        /// How many the row is for: 2 in "Pancakes (two)".
        var count: Double? { NutritionTable.numbers(in: about).first }
    }

    struct Choice: Sendable, Hashable {
        var what: String
        var options: [String] = []
    }

    struct Match: Sendable {
        var row: Row
        var quantity: Double
        /// Named just as it was said.
        var exact: Bool
    }

    // MARK: Matching

    /// The row for a food as said. "Double egg" is the "Two-Egger"; "two pancakes" is one "Pancakes (two)".
    static func find(_ said: SpokenItem, in rows: [Row]) -> Match? {
        let words = canonical(said.phrase ?? said.name)
        let named = words.filter { Double($0) != nil }.compactMap(Double.init).first
        let plain = words.filter { Double($0) == nil }
        guard !plain.isEmpty else { return nil }
        let count = named ?? said.quantity

        var best: [(score: Double, match: Match)] = []
        for row in rows {
            let name = canonical(row.name), about = canonical(row.about)
            let nameNumber = name.compactMap(Double.init).first
            // A "One-Egger" is never a double.
            if let named, nameNumber != named, row.count != named { continue }
            if let count, let nameNumber, count != 1, nameNumber != count { continue }

            var hits = 0.0, inName = 0.0, exact = true
            for word in plain {
                let own = name.map { likeness(word, $0) }.max() ?? 0
                let likeness = max(own, about.map { self.likeness(word, $0) }.max() ?? 0)
                hits += likeness
                inName += own
                if own < 1 { exact = false }
                if likeness == 0 { hits = -.infinity }
            }
            guard hits > 0, inName > 0 else { continue }
            let names = Double(name.filter { Double($0) == nil }.count)
            var score = hits / Double(plain.count) + min(1, inName / max(1, names))
            if let count, nameNumber == count || row.count == count { score += named == nil ? 0.1 : 0.4 }
            // A "Giant Hamburger" is a hamburger; a "Hamburger patty" is a patty.
            if let kind = plain.last, let its = name.last(where: { Double($0) == nil }), likeness(kind, its) > 0 { score += 0.2 }
            // "Didn't eat the hash browns" says it's the one that comes with them.
            if !said.without.isEmpty, said.without.allSatisfy({ includes($0, row) }) { score += 0.3 }

            let quantity: Double = if let count, nameNumber == count || row.count == count { 1 }
                else if let each = row.count, let asked = said.quantity { asked / each }
                else { said.quantity ?? 1 }
            best.append((score, Match(row: row, quantity: quantity, exact: exact && inName >= names)))
        }
        guard let top = best.map(\.score).max(), top >= 1.2 else { return nil }
        let tied = best.filter { $0.score > top - 0.001 }.map(\.match)
        // Bacon is listed with every breakfast, half or full: the usual one.
        let usual = Dictionary(grouping: tied, by: \.row.kcal).max { ($0.value.count, -$0.key) < ($1.value.count, -$1.key) }?.key
        return tied.first { $0.row.kcal == usual }
    }

    /// Whether the guide says this comes with the dish.
    static func includes(_ food: String, _ row: Row) -> Bool {
        let have = canonical(row.about) + canonical(row.name)
        let words = canonical(food).filter { Double($0) == nil }
        return !words.isEmpty && words.allSatisfy { word in have.contains { likeness(word, $0) > 0 } }
    }

    /// `row` without a food that comes with it, when the guide lists that food by itself.
    static func take(_ food: String, off row: Row, in rows: [Row]) -> Row? {
        guard includes(food, row), let part = find(SpokenItem(name: food), in: rows)?.row, part.name != row.name,
              part.kcal < row.kcal * 0.9 else { return nil }
        var left = row
        func minus(_ a: Double, _ b: Double) -> Double { max(0, a - b) }
        left.kcal = minus(row.kcal, part.kcal)
        left.protein = minus(row.protein, part.protein)
        left.carbs = minus(row.carbs, part.carbs)
        left.fat = minus(row.fat, part.fat)
        for key in [\Row.saturatedFat, \.cholesterol, \.sodium, \.fiber, \.sugar] {
            left[keyPath: key] = row[keyPath: key].flatMap { a in part[keyPath: key].map { minus(a, $0) } }
        }
        return left
    }

    private static let counts: [String: String] = [
        "single": "1", "one": "1", "double": "2", "two": "2", "triple": "3", "three": "3", "quad": "4", "four": "4", "five": "5", "six": "6",
    ]
    private static let filler: Set<String> = ["a", "an", "the", "of", "with", "w", "and", "some", "my", "order", "side", "plate"]

    /// Words to compare by: singular, numbers as digits, "hash browns" as one word.
    static func canonical(_ text: String) -> [String] {
        let words = FoodSearch.tokens(text).filter { !filler.contains($0) }.map { counts[$0] ?? FoodSearch.singular($0) }
        var out: [String] = []
        for word in words {
            if word == "brown", out.last == "hash" { out[out.count - 1] = "hashbrown" } else { out.append(word) }
        }
        return out
    }

    /// 1 for the same word, less for a form of it ("egg" and "egger", "burger" and "cheeseburger").
    static func likeness(_ a: String, _ b: String) -> Double {
        if a == b { return 1 }
        guard Double(a) == nil, Double(b) == nil else { return 0 }
        let (short, long) = a.count < b.count ? (a, b) : (b, a)
        if short.count >= 3, long.hasPrefix(short), long.count - short.count <= 2 { return 0.7 }
        if short.count >= 5, long.hasSuffix(short) { return 0.7 }
        return 0
    }

    static func numbers(in text: String) -> [Double] { canonical(text).compactMap(Double.init) }

    // MARK: Reading

    private enum Column { case kcal, fatKcal, fat, saturated, cholesterol, sodium, carbs, fiber, sugar, protein, other }

    /// Every row whose numbers add up. Empty when the text has no nutrition table.
    static func rows(in lines: [String]) -> [Row] {
        let columns = columns(in: lines)
        guard !columns.isEmpty else { return [] }
        var rows: [Row] = []
        /// Lines without numbers since the last row: a name, the first part of one, or a heading.
        var pending: [String] = []
        var dish: Int?
        var choosing = false

        for line in joined(lines, columns: columns.count) {
            guard let (label, values) = split(line, columns: columns.count) else {
                if labels(in: line).count > 0 { continue }
                if let r = line.range(of: #"(?i)^choice of "#, options: .regularExpression), let dish {
                    rows[dish].choices.append(Choice(what: line[r.upperBound...].lowercased()))
                    choosing = true
                } else if choosing, line.hasPrefix("(") {
                    continue
                } else {
                    choosing = false
                    pending = pending.suffix(2) + [line]
                }
                continue
            }
            // "(eggs & hashbrowns) 700" belongs to the "Two-Egger" above it.
            var name = label
            while let first = name.first, first == "(" || first.isLowercase, let above = pending.popLast() { name = above + " " + name }
            pending = []
            guard var row = row(values, columns), name.contains(where: \.isLetter) else { continue }
            let parts = name.components(separatedBy: CharacterSet(charactersIn: "()"))
            row.name = clean(stride(from: 0, to: parts.count, by: 2).map { parts[$0] }.joined(separator: " "))
            row.about = clean(stride(from: 1, to: parts.count, by: 2).map { parts[$0] }.joined(separator: " "))
            guard !row.name.isEmpty else { continue }
            rows.append(row)
            if choosing, let dish {
                rows[dish].choices[rows[dish].choices.count - 1].options.append(row.name)
            } else {
                dish = rows.count - 1
            }
        }
        return rows
    }

    /// The numbers under their headings, or nil when they can't be right: calories have to match the macros.
    private static func row(_ values: [Double], _ columns: [Column]) -> Row? {
        func value(_ column: Column) -> Double? { columns.firstIndex(of: column).map { values[$0] } }
        guard let kcal = value(.kcal), let protein = value(.protein), let carbs = value(.carbs), var fat = value(.fat) else { return nil }
        func adds(_ fat: Double) -> Bool { abs(4 * protein + 4 * carbs + 9 * fat - kcal) <= max(40, kcal * 0.25) }
        if !adds(fat) {
            // A misprinted fat, when calories from fat are listed too.
            guard let other = value(.fatKcal).map({ ($0 / 9).rounded() }), adds(other) else { return nil }
            fat = other
        }
        return Row(name: "", kcal: kcal, protein: protein, carbs: carbs, fat: fat, saturatedFat: value(.saturated),
                   cholesterol: value(.cholesterol), sodium: value(.sodium), fiber: value(.fiber), sugar: value(.sugar))
    }

    /// The headings in order, from the first place they're all together.
    private static func columns(in lines: [String]) -> [Column] {
        var run: [Column] = []
        func isWhole(_ c: [Column]) -> Bool { [Column.kcal, .fat, .carbs, .protein].allSatisfy(c.contains) }
        for line in lines + [""] {
            let found = labels(in: line)
            // A sentence that mentions calories isn't a heading.
            if !found.isEmpty, FoodSearch.tokens(line).count <= found.count * 5 {
                run += found
                continue
            }
            if isWhole(run) { break }
            run = []
        }
        guard isWhole(run), let first = run.firstIndex(of: .kcal) else { return [] }
        // Some guides repeat the headings on each page; one set is enough.
        let set = Array(run[first...])
        let again = set.dropFirst().firstIndex(of: .kcal) ?? set.count
        return Array(set[..<again])
    }

    private static func labels(in line: String) -> [Column] {
        let text = line.lowercased()
        guard text.count < 400, let regex = try? NSRegularExpression(pattern:
            #"(cal(?:ories|\.)?\s*(?:from|\(?fat)\s*fat|fat cal(?:ories)?)|(calories|\bkcal\b|^cal\.?$)|(sat(?:urated|\.)?\s*fat)|(trans\s*fat)|((?:total\s*)?fat\b)|(cholesterol|\bchol\b)|(sodium)|(carb(?:ohydrate)?s?\b)|(fib(?:er|re))|(sugars?\b)|(protein)|(vitamin [a-d]\b|calcium|\biron\b|potassium)"#)
        else { return [] }
        let kinds: [Column] = [.fatKcal, .kcal, .saturated, .other, .fat, .cholesterol, .sodium, .carbs, .fiber, .sugar, .protein, .other]
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { m in
            kinds.indices.first { m.range(at: $0 + 1).location != NSNotFound }.map { kinds[$0] }
        }
    }

    /// A web table's cells come one to a line: put each row's numbers back after its name.
    private static func joined(_ lines: [String], columns: Int) -> [String] {
        var out: [String] = []
        for line in lines {
            let line = line.replacingOccurrences(of: #"<\s+"#, with: "<", options: .regularExpression)
            let isNumbers = line.split(separator: " ").allSatisfy { number($0) != nil }
            if isNumbers, let last = out.last, split(last, columns: columns) == nil { out[out.count - 1] = last + " " + line } else { out.append(line) }
        }
        return out
    }

    /// "Hashbrowns 440 240 27 … s" → the name and its numbers. nil without a number for every column.
    private static func split(_ line: String, columns: Int) -> (String, [Double])? {
        var words = line.split(separator: " ")
        // Allergen letters: "e, m, s, w"
        while let last = words.last, words.count > columns, last.trimmingCharacters(in: .punctuationCharacters).count == 1,
              last.first?.isLetter == true { words.removeLast() }
        let values = words.reversed().prefix { number($0) != nil }.reversed().compactMap(number)
        guard values.count >= columns else { return nil }
        return (words.dropLast(columns).joined(separator: " "), Array(values.suffix(columns)))
    }

    /// "1,050", "<1", "12g", and "**" or "–" for almost none.
    private static func number(_ word: Substring) -> Double? {
        if ["*", "**", "-", "–", "—"].contains(word) { return 0 }
        guard word.range(of: #"^<?[\d,]*\.?\d+(g|mg)?$"#, options: .regularExpression) != nil else { return nil }
        return Double(word.filter { $0.isNumber || $0 == "." })
    }

    private static func clean(_ text: String) -> String {
        text.replacingOccurrences(of: #"[*†‡®™]"#, with: "", options: .regularExpression)
            .split(separator: " ").joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: " ,:-–"))
    }
}
