import Foundation

/// The vitamins, minerals and other nutrients Tally tracks beyond calories, macros, fiber, sugar and sodium.
/// Raw values are USDA FoodData Central nutrient ids, the `nutrient_id` of core.sqlite's `nutrient` table
/// (see scripts/build_core_db.py). They stay the same across database rebuilds, so logged entries store
/// amounts keyed by them.
enum Micronutrient: Int, CaseIterable, Identifiable, Sendable {
    case caffeine = 1057
    case saturatedFat = 1258
    case cholesterol = 1253
    case calcium = 1087
    case iron = 1089
    case magnesium = 1090
    case phosphorus = 1091
    case potassium = 1092
    case zinc = 1095
    case selenium = 1103
    case vitaminA = 1106
    case vitaminC = 1162
    case vitaminD = 1114
    case vitaminE = 1109
    case vitaminK = 1185
    case thiamin = 1165
    case riboflavin = 1166
    case niacin = 1167
    case vitaminB6 = 1175
    case folate = 1190
    case vitaminB12 = 1178

    enum Group: String, CaseIterable, Identifiable {
        case other = "Other"
        case fats = "Fats"
        case vitamins = "Vitamins"
        case minerals = "Minerals"
        var id: String { rawValue }
    }

    var id: Int { rawValue }

    /// Every id, for the database query.
    static let ids = allCases.map(\.rawValue)

    var name: String {
        switch self {
        case .caffeine: "Caffeine"
        case .saturatedFat: "Saturated fat"
        case .cholesterol: "Cholesterol"
        case .calcium: "Calcium"
        case .iron: "Iron"
        case .magnesium: "Magnesium"
        case .phosphorus: "Phosphorus"
        case .potassium: "Potassium"
        case .zinc: "Zinc"
        case .selenium: "Selenium"
        case .vitaminA: "Vitamin A"
        case .vitaminC: "Vitamin C"
        case .vitaminD: "Vitamin D"
        case .vitaminE: "Vitamin E"
        case .vitaminK: "Vitamin K"
        case .thiamin: "Thiamin (B1)"
        case .riboflavin: "Riboflavin (B2)"
        case .niacin: "Niacin (B3)"
        case .vitaminB6: "Vitamin B6"
        case .folate: "Folate"
        case .vitaminB12: "Vitamin B12"
        }
    }

    /// For tight spots like the Nutrients card: "Vitamin B1", "Sat. fat".
    var shortName: String {
        switch self {
        case .saturatedFat: "Sat. fat"
        case .thiamin: "Vitamin B1"
        case .riboflavin: "Vitamin B2"
        case .niacin: "Vitamin B3"
        default: name
        }
    }

    /// The unit USDA gives the amount in.
    var unit: String {
        switch self {
        case .saturatedFat: "g"
        case .selenium, .vitaminA, .vitaminD, .vitaminK, .folate, .vitaminB12: "µg"
        default: "mg"
        }
    }

    var group: Group {
        switch self {
        case .caffeine: .other
        case .saturatedFat, .cholesterol: .fats
        case .calcium, .iron, .magnesium, .phosphorus, .potassium, .zinc, .selenium: .minerals
        default: .vitamins
        }
    }

    /// FDA Daily Value for adults (the %DV on nutrition labels), in `unit`. Caffeine has none: it uses
    /// `Micronutrient.caffeineLimit` instead.
    var dailyValue: Double? {
        switch self {
        case .caffeine: nil
        case .saturatedFat: 20
        case .cholesterol: 300
        case .calcium: 1300
        case .iron: 18
        case .magnesium: 420
        case .phosphorus: 1250
        case .potassium: 4700
        case .zinc: 11
        case .selenium: 55
        case .vitaminA: 900
        case .vitaminC: 90
        case .vitaminD: 20
        case .vitaminE: 15
        case .vitaminK: 120
        case .thiamin: 1.2
        case .riboflavin: 1.3
        case .niacin: 16
        case .vitaminB6: 1.7
        case .folate: 400
        case .vitaminB12: 2.4
        }
    }

    /// Saturated fat and cholesterol are limits to stay under; the rest are amounts to reach.
    var isLimit: Bool { self == .caffeine || self == .saturatedFat || self == .cholesterol }

    /// The day's target in `unit`: the Daily Value, or the caffeine limit you've set.
    func target(defaults: UserDefaults = .standard) -> Double? {
        self == .caffeine ? Self.caffeineLimit(defaults: defaults) : dailyValue
    }

    /// "95 mg", "1.2 µg", "0.4 g"
    func format(_ amount: Double) -> String {
        "\(amount.formatted(.number.precision(.fractionLength(0...Self.digits(amount))))) \(unit)"
    }

    /// Too little to show: `format` would print "0 mg". Food Detail leaves these out.
    func isTrace(_ amount: Double) -> Bool {
        (amount * 100).rounded() == 0
    }

    /// "14%", "<1%" for a trace that isn't zero; nil without a Daily Value.
    func percentOfDailyValue(_ amount: Double) -> String? {
        guard let dv = dailyValue, dv > 0 else { return nil }
        let pct = amount / dv * 100
        return pct > 0 && pct < 0.5 ? "<1%" : "\(Int(pct.rounded()))%"
    }

    private static func digits(_ amount: Double) -> Int { amount >= 10 ? 0 : amount >= 1 ? 1 : 2 }

    // MARK: Sanity checks

    /// The most any food plausibly has per 100 g, in `unit`: a little above the richest foods (dried herbs, organ
    /// meats, fish liver oil, nutritional yeast, instant coffee). Above this the number is a data-entry or unit
    /// mistake (mg typed as g is 1000× too much), so it's dropped rather than shown.
    var ceilingPer100g: Double {
        switch self {
        case .caffeine: 4000         // instant coffee powder ~3100 mg
        case .saturatedFat: 100
        case .cholesterol: 4000      // beef brain ~3100 mg
        case .calcium: 3000          // dried herbs ~2200 mg
        case .iron: 150              // dried thyme ~124 mg
        case .magnesium: 1500        // rice bran ~780 mg
        case .phosphorus: 3000       // rice bran ~1700 mg
        case .potassium: 6000        // instant coffee ~3500 mg
        case .zinc: 200              // oysters ~90 mg
        case .selenium: 3000         // Brazil nuts ~1900 µg
        case .vitaminA: 40000        // cod liver oil ~30000 µg
        case .vitaminC: 5000         // acerola ~1700 mg, fortified drink powders
        case .vitaminD: 300          // cod liver oil ~250 µg
        case .vitaminE: 300          // wheat germ oil ~150 mg
        case .vitaminK: 3000         // dried basil ~1700 µg
        case .thiamin, .riboflavin, .vitaminB6: 200  // fortified nutritional yeast
        case .niacin: 500
        case .folate: 10000
        case .vitaminB12: 5000
        }
    }

    /// Amounts per 100 g keyed by nutrient id, without unknown ids, negatives, NaN and values above
    /// `ceilingPer100g`.
    static func plausible(_ micros: [Int: Double]) -> [Int: Double] {
        micros.filter { id, amount in
            guard let nutrient = Micronutrient(rawValue: id) else { return false }
            return amount.isFinite && amount >= 0 && amount <= nutrient.ceilingPer100g
        }
    }

    // MARK: Caffeine limit

    static let caffeineLimitKey = "goal.caffeine"
    /// FDA: up to 400 mg a day is not generally linked to negative effects in healthy adults.
    static let defaultCaffeineLimit: Double = 400

    static func caffeineLimit(defaults: UserDefaults = .standard) -> Double {
        let v = defaults.double(forKey: caffeineLimitKey)
        return v > 0 ? v : defaultCaffeineLimit
    }

    // MARK: Storage

    /// Amounts keyed by nutrient id, as JSON, for SwiftData attributes. nil for an empty dictionary.
    static func encode(_ micros: [Int: Double]) -> Data? {
        micros.isEmpty ? nil : try? JSONEncoder().encode(micros)
    }

    static func decode(_ data: Data?) -> [Int: Double] {
        guard let data else { return [:] }
        return (try? JSONDecoder().decode([Int: Double].self, from: data)) ?? [:]
    }
}

/// How many of a day's logged foods have a number for each nutrient. A food with no number adds nothing to the
/// total, so "Data for 2 of 5 foods" says the total may be low.
struct MicronutrientCoverage: Hashable, Sendable {
    /// Foods logged (quick adds included).
    var foods = 0
    /// Foods with a number for each nutrient, keyed by `Micronutrient` id.
    var knownByID: [Int: Int] = [:]

    init() {}

    /// One dictionary per logged food (`LogEntry.micros`).
    init(_ foods: [[Int: Double]]) {
        self.foods = foods.count
        for micros in foods {
            for id in micros.keys { knownByID[id, default: 0] += 1 }
        }
    }

    func known(_ nutrient: Micronutrient) -> Int { knownByID[nutrient.rawValue] ?? 0 }

    func isComplete(_ nutrient: Micronutrient) -> Bool { known(nutrient) >= foods }

    /// "Data for 2 of 5 foods", "No data for today's foods", or nil when every food has a number.
    /// `whose` names the foods: "today's", "this week's".
    func label(_ nutrient: Micronutrient, whose: String = "today's") -> String? {
        let n = known(nutrient)
        if n >= foods { return nil }
        if n == 0 { return foods == 1 ? "No data for \(whose) food" : "No data for \(whose) foods" }
        return "Data for \(n) of \(foods) foods"
    }
}
