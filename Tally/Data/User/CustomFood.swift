import Foundation

/// A food you enter from a nutrition label. The label gives numbers per serving; Tally stores every food per
/// 100 g, so this converts both ways. Saved as a `UserFood`, so search, My Foods, favorites and barcode
/// lookups treat it like any food you've logged.
struct CustomFood: Equatable {
    enum Unit: String, CaseIterable, Identifiable {
        case g, ml
        var id: String { rawValue }
    }

    static let source = "custom"
    static let defaultServing = "1 serving"

    var name = ""
    var brand = ""
    /// What one serving is called on the label: "1 bar", "2 cookies", "1 cup".
    var servingLabel = CustomFood.defaultServing
    /// Weight (or volume) of one serving. nil: the food is logged per serving only, like most restaurant items.
    var servingAmount: Double?
    var servingUnit = Unit.g
    /// Per serving. kcal nil means "work it out from the macros".
    var kcal: Double?
    var protein: Double?
    var carbs: Double?
    var fat: Double?
    var fiber: Double?
    var sugar: Double?
    /// mg
    var sodium: Double?
    /// mg, for energy drinks and coffee-shop drinks the food database has no caffeine number for.
    var caffeine: Double?
    /// The rest of what a US Nutrition Facts label must show, per serving, in `Micronutrient.unit`
    /// (g for saturated fat, µg for vitamin D, mg for the others). nil: left blank, so unknown.
    var saturatedFat: Double?
    var cholesterol: Double?
    var vitaminD: Double?
    var calcium: Double?
    var iron: Double?
    var potassium: Double?
    /// Normalized (see `Barcode.normalized`), when created after a barcode scan missed.
    var barcode: String?

    /// The per-serving fields that are saved as micronutrients.
    static var microFields: [(nutrient: Micronutrient, field: WritableKeyPath<CustomFood, Double?>)] { [
        (.caffeine, \.caffeine), (.saturatedFat, \.saturatedFat), (.cholesterol, \.cholesterol),
        (.vitaminD, \.vitaminD), (.calcium, \.calcium), (.iron, \.iron), (.potassium, \.potassium),
    ] }

    static func isCustom(_ sourceID: String) -> Bool { sourceID.hasPrefix(source + ":") }
    static func newSourceID() -> String { "\(source):\(UUID().uuidString.lowercased())" }

    /// Calories from the macros (4 / 4 / 9 kcal per gram), when any macro is filled in.
    var macroKcal: Double? {
        guard protein != nil || carbs != nil || fat != nil else { return nil }
        return 4 * (protein ?? 0) + 4 * (carbs ?? 0) + 9 * (fat ?? 0)
    }

    var resolvedKcal: Double? { kcal ?? macroKcal }

    var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var isValid: Bool {
        !trimmedName.isEmpty && resolvedKcal != nil && (servingAmount.map { $0 > 0 } ?? true)
    }

    /// The serving as a portion: "1 bar" weighing 40 g, or "1 cup (240 ml)" (1 ml counted as 1 g).
    /// Serving-only foods get a nominal 100 g, so their nutrients per 100 g are the label's per serving.
    var portion: Portion {
        let label = servingLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = label.isEmpty ? Self.defaultServing : label
        guard let amount = servingAmount, amount > 0 else { return Portion(label: base, grams: 100) }
        switch servingUnit {
        case .g: return Portion(label: base, grams: amount)
        case .ml: return Portion(label: "\(base) (\(Self.format(amount)) ml)", grams: amount)
        }
    }

    /// The food as Food Detail and the diary see it, under `sourceID`. nil until `isValid`.
    func detail(sourceID: String) -> FoodDetail? {
        guard isValid, let kcal = resolvedKcal else { return nil }
        let p = portion
        let f = 100 / p.grams
        let brandText = brand.trimmingCharacters(in: .whitespacesAndNewlines)
        let summary = FoodSummary(id: 0, sourceID: sourceID, name: trimmedName,
                                  brand: brandText.isEmpty ? nil : brandText, kind: Self.source, source: Self.source,
                                  kcal: kcal * f, protein: (protein ?? 0) * f, carbs: (carbs ?? 0) * f,
                                  fat: (fat ?? 0) * f, defaultPortion: p, servingOnly: servingAmount == nil)
        var micros: [Int: Double] = [:]
        for (nutrient, field) in Self.microFields {
            if let x = self[keyPath: field] { micros[nutrient.rawValue] = x * f }
        }
        return FoodDetail(summary: summary, fiber: fiber.map { $0 * f }, sugar: sugar.map { $0 * f },
                          sodium: sodium.map { $0 * f },
                          portions: [p] + (servingAmount == nil ? [] : [.gram, .ounce]), dataYear: nil,
                          micros: micros)
    }

    init() {}

    /// Back to the label's numbers, for editing.
    init(_ food: FoodDetail, barcode: String? = nil) {
        let s = food.summary
        name = s.name
        brand = s.brand ?? ""
        self.barcode = barcode
        let p = food.portions.first(where: { $0 != .gram && $0 != .ounce }) ?? Portion(label: Self.defaultServing, grams: 100)
        if s.servingOnly {
            servingLabel = p.label
        } else {
            servingAmount = p.grams
            let mlSuffix = " (\(Self.format(p.grams)) ml)"
            if p.label.hasSuffix(mlSuffix) {
                servingUnit = .ml
                servingLabel = String(p.label.dropLast(mlSuffix.count))
            } else {
                servingLabel = p.label
            }
        }
        let f = p.grams / 100
        // Rounded to 0.1, so 200 kcal doesn't come back as 199.99999.
        func back(_ x: Double) -> Double { (x * f * 10).rounded() / 10 }
        kcal = back(s.kcal)
        protein = back(s.protein)
        carbs = back(s.carbs)
        fat = back(s.fat)
        fiber = food.fiber.map(back)
        sugar = food.sugar.map(back)
        sodium = food.sodium.map(back)
        for (nutrient, field) in Self.microFields {
            self[keyPath: field] = food.micros[nutrient.rawValue].map(back)
        }
    }

    static func format(_ x: Double) -> String {
        x.formatted(.number.precision(.fractionLength(0...1)).grouping(.never))
    }
}
