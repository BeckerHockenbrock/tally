import Foundation

/// A search result. Nutrients are per 100 g.
struct FoodSummary: Identifiable, Hashable, Sendable {
    let id: Int64
    let sourceID: String          // stable across DB rebuilds ("fndds:2705384"); rowids are not
    let name: String
    let brand: String?
    let kind: String              // generic | restaurant | branded
    let source: String
    let kcal: Double
    let protein: Double
    let carbs: Double
    let fat: Double
    let defaultPortion: Portion?
    /// No known weight (most restaurant items): one nominal 100 g serving, and no g/oz units.
    var servingOnly = false
    var score: Double = 0
    /// Listed under "Your foods": you've logged or scanned it and it matches the whole query.
    var personal = false
    /// The database's category ("Beef Products", "Burgers", "Yogurt"), for the food's icon (see `FoodIcons`).
    var category: String? = nil
    /// Checked against a second source (see `FoodDatabase.isVerified`): shows a check mark.
    var verified: Bool { FoodDatabase.isVerified(sourceID) }

    var subtitle: String {
        var parts: [String] = []
        if let brand { parts.append(brand) }
        if let p = defaultPortion {
            parts.append("\(p.label) · \(Int(Nutrition.labelKcal(kcal * p.grams / 100))) kcal")
        } else {
            parts.append("100 g · \(Int(Nutrition.labelKcal(kcal))) kcal")
        }
        return parts.joined(separator: " · ")
    }
}

struct Portion: Hashable, Sendable, Identifiable {
    var id: String { label }
    let label: String
    let grams: Double

    static let gram = Portion(label: "g", grams: 1)
    static let ounce = Portion(label: "oz", grams: 28.3495)
}

/// Everything Food Detail needs. Nutrients are per 100 g.
struct FoodDetail: Hashable, Sendable {
    let summary: FoodSummary
    let fiber: Double?
    let sugar: Double?
    let sodium: Double?
    /// The food's own portions ("1 large (50 g)") followed by g and oz (not for serving-only foods).
    let portions: [Portion]
    /// Year the nutrition was published (restaurant menus), if known.
    var dataYear: Int?
    /// Vitamins, minerals and caffeine per 100 g, keyed by `Micronutrient` id. Only what the source has: USDA
    /// foods, grocery labels, caffeine for chain drinks (scripts/data/caffeine.csv). Missing means unknown, not 0.
    var micros: [Int: Double] = [:]

    /// What a food opens with, and what one-tap "+" logs: last time's amount when that unit still exists,
    /// else 1 of the food's first portion ("1 large"), else 100 g.
    /// `grams`: the total weight of what was logged, for when `unit` no longer exists (a data refresh renamed
    /// "1 serving" to "1 cup (240 ml)"). The same weight is kept, in a unit of the same size or in grams, so
    /// editing an entry doesn't quietly change how much you ate.
    func startingAmount(quantity: Double? = nil, unit: String? = nil,
                        grams: Double? = nil) -> (quantity: Double, portion: Portion) {
        let quantity = quantity.flatMap { $0 > 0 ? $0 : nil }
        if let unit, let match = portions.first(where: { $0.label == unit }) {
            return (quantity ?? 1, match)
        }
        if let grams, grams > 0 {
            if let quantity, let same = portions.first(where: { abs($0.grams * quantity - grams) <= grams * 0.005 }) {
                return (quantity, same)
            }
            if portions.contains(.gram) { return ((grams * 10).rounded() / 10, .gram) }
            // Serving-only foods have no grams: their weights are servings × 100.
            if let first = portions.first, first.grams > 0 { return ((grams / first.grams * 100).rounded() / 100, first) }
        }
        if let first = portions.first, first != .gram { return (1, first) }
        return (100, .gram)
    }

    func nutrition(grams: Double) -> Nutrition {
        let f = grams / 100
        let s = summary
        return Nutrition(kcal: s.kcal * f, protein: s.protein * f, carbs: s.carbs * f, fat: s.fat * f,
                         fiber: fiber.map { $0 * f }, sugar: sugar.map { $0 * f }, sodium: sodium.map { $0 * f },
                         micros: micros.mapValues { $0 * f })
    }
}

struct Nutrition: Hashable, Sendable {
    var kcal: Double
    var protein: Double
    var carbs: Double
    var fat: Double
    var fiber: Double?
    var sugar: Double?
    var sodium: Double?
    /// Vitamins, minerals and caffeine, keyed by `Micronutrient` id. A nutrient missing here is unknown, not 0.
    var micros: [Int: Double] = [:]

    static let zero = Nutrition(kcal: 0, protein: 0, carbs: 0, fat: 0)

    /// Calories and macros rounded the way US nutrition labels round them: calories to the nearest 10 (nearest 5
    /// at 50 and under, 0 under 5), grams of protein, carbs and fat to whole grams. Our numbers are per-100 g data
    /// times your amount, so "148" is no more accurate than the package's "150", and matching the package reads
    /// as right. Fiber, sugar, sodium and micronutrients are left as they are.
    var labelRounded: Nutrition {
        var n = self
        n.kcal = Self.labelKcal(kcal)
        n.protein = protein.rounded(); n.carbs = carbs.rounded(); n.fat = fat.rounded()
        return n
    }

    /// 148 → 150, 42 → 40, 47 → 45, 3 → 0.
    static func labelKcal(_ kcal: Double) -> Double {
        guard kcal.isFinite, kcal >= 5 else { return 0 }
        return kcal <= 50 ? (kcal / 5).rounded() * 5 : (kcal / 10).rounded() * 10
    }

    static func + (a: Nutrition, b: Nutrition) -> Nutrition {
        Nutrition(kcal: a.kcal + b.kcal, protein: a.protein + b.protein, carbs: a.carbs + b.carbs, fat: a.fat + b.fat,
                  fiber: sum(a.fiber, b.fiber), sugar: sum(a.sugar, b.sugar), sodium: sum(a.sodium, b.sodium),
                  micros: a.micros.merging(b.micros, uniquingKeysWith: +))
    }

    /// Every amount divided by `n` (averages).
    func divided(by n: Double) -> Nutrition {
        Nutrition(kcal: kcal / n, protein: protein / n, carbs: carbs / n, fat: fat / n,
                  fiber: fiber.map { $0 / n }, sugar: sugar.map { $0 / n }, sodium: sodium.map { $0 / n },
                  micros: micros.mapValues { $0 / n })
    }

    func amount(_ nutrient: Micronutrient) -> Double? { micros[nutrient.rawValue] }

    private static func sum(_ a: Double?, _ b: Double?) -> Double? {
        switch (a, b) {
        case let (x?, y?): x + y
        case let (x?, nil): x
        case let (nil, y?): y
        default: nil
        }
    }
}
