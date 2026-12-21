import Foundation

/// Estimates a dish no database has from the same kind of dish at sit-down chains, which publish their numbers.
///
/// Tried against about 800 published dishes with their own chain left out: typically 35 to 40% off, and inside `range` about
/// six times in ten. Apple Intelligence's own guesses were 70 to 90% off, so it never supplies a number.
struct SimilarDishes: Sendable {
    /// One serving as its chain publishes it.
    struct Dish: Sendable {
        let name: String
        let brand: String
        let kcal, protein, carbs, fat: Double
        let words: Set<String>
        /// What it is: "carbonara" in "Chicken Carbonara with Bacon".
        let kind: String?
        /// A kids', half or side portion.
        let small: Bool

        init(name: String, brand: String, kcal: Double, protein: Double, carbs: Double, fat: Double) {
            self.name = name; self.brand = brand
            self.kcal = kcal; self.protein = protein; self.carbs = carbs; self.fat = fat
            let all = SimilarDishes.words(name)
            words = Set(all)
            kind = SimilarDishes.kind(name)
            small = !words.isDisjoint(with: SimilarDishes.smallWords) || name.contains("1/2")
        }
    }

    struct Estimate: Hashable, Sendable {
        var kcal, protein, carbs, fat: Double
        /// How many restaurants the similar dishes are from.
        var restaurants: Int
        /// 0 to 1: how much the closest dish is named like this one.
        var closeness: Double
        /// A few of them, closest first: "Bucatini Carbonara (Carrabba's Italian Grill)".
        var examples: [String]

        /// Where the real number probably is.
        var range: ClosedRange<Double> {
            func round50(_ x: Double) -> Double { max(50, (x / 50).rounded() * 50) }
            return round50(kcal / SimilarDishes.spread)...round50(kcal * SimilarDishes.spread)
        }
    }

    static let spread = 1.5
    /// Below this, similar dishes do no better than always guessing the same number.
    static let close = 0.45

    static let shared = SimilarDishes(FoodDatabase.shared?.sitDownDishes ?? [])

    private let dishes: [Dish]
    private let weights: [String: Double]
    private let unseen: Double

    init(_ dishes: [Dish]) {
        self.dishes = dishes
        var counts: [String: Int] = [:]
        for dish in dishes { for word in dish.words { counts[word, default: 0] += 1 } }
        let n = Double(dishes.count)
        // Rare words say more: "carbonara" over "chicken".
        weights = counts.mapValues { log(1 + n / Double(1 + $0)) }
        unseen = log(1 + n)
    }

    /// nil when nothing is close enough. `excluding`: a chain to leave out (for checking against its own dishes).
    func estimate(_ name: String, excluding: String? = nil) -> Estimate? {
        let words = Set(Self.words(name)), kind = Self.kind(name)
        guard !words.isEmpty else { return nil }
        let total = words.reduce(0) { $0 + weight($1) }
        let small = !words.isDisjoint(with: Self.smallWords)
        var matches: [(score: Double, dish: Dish)] = []
        for dish in dishes where dish.brand != excluding && (small || !dish.small) {
            let shared = words.intersection(dish.words).reduce(0) { $0 + weight($1) }
            guard shared > 0 else { continue }
            let extra = dish.words.subtracting(words).reduce(0) { $0 + weight($1) }
            var score = shared / total * shared / (shared + 0.35 * extra)
            if let kind, !dish.words.contains(kind) { score *= 0.5 }
            // "Coffee" isn't a coffee cake.
            if let theirs = dish.kind, !words.contains(theirs) { score *= 0.6 }
            matches.append((score, dish))
        }
        matches.sort { $0.score > $1.score }
        guard let best = matches.first, best.score >= Self.close else { return nil }

        // The closest twelve, at most two from a chain, so one chain's sizes don't decide it.
        var perBrand: [String: Int] = [:]
        var used: [(score: Double, dish: Dish)] = []
        for match in matches {
            guard used.count < 12, match.score >= best.score * 0.4 else { break }
            guard perBrand[match.dish.brand, default: 0] < 2 else { continue }
            perBrand[match.dish.brand, default: 0] += 1
            used.append(match)
        }
        let half = used.reduce(0) { $0 + $1.score } / 2
        var sum = 0.0, kcal = best.dish.kcal
        for match in used.sorted(by: { $0.dish.kcal < $1.dish.kcal }) {
            sum += match.score
            if sum >= half { kcal = match.dish.kcal; break }
        }
        // The macros in their usual share, for that many calories.
        let energy = used.reduce(0) { $0 + $1.score * $1.dish.kcal }
        func macro(_ key: KeyPath<Dish, Double>) -> Double { used.reduce(0) { $0 + $1.score * $1.dish[keyPath: key] } / energy * kcal }
        return Estimate(kcal: kcal, protein: macro(\.protein), carbs: macro(\.carbs), fat: macro(\.fat),
                        restaurants: perBrand.count, closeness: best.score,
                        examples: used.prefix(3).map { "\($0.dish.name) (\($0.dish.brand))" })
    }

    private func weight(_ word: String) -> Double { weights[word] ?? unseen }

    static let smallWords: Set<String> = ["kid", "half", "lunch", "mini", "petite", "small", "side", "add", "combo", "create", "topping"]
    private static let ignored: Set<String> = [
        "with", "and", "of", "the", "a", "an", "in", "on", "or", "our", "served", "for", "style", "classic", "signature", "famous",
        "regional", "fresh", "house", "housemade", "homemade", "original", "new",
    ]

    static func words(_ name: String) -> [String] {
        FoodSearch.tokens(name).map(FoodSearch.singular).filter { !ignored.contains($0) && $0.first?.isNumber != true }
    }

    /// The last word before "with" or a comma.
    static func kind(_ name: String) -> String? {
        let main = name.lowercased().split(separator: ",").first.map(String.init) ?? name
        return words(main.components(separatedBy: " with ")[0]).last
    }
}
