import SwiftUI

/// "Targets ›": the day's caffeine, vitamins and minerals against their targets (the caffeine limit you set,
/// and FDA Daily Values for the rest).
struct NutrientsSheet: View {
    @Environment(\.dismiss) private var dismiss
    let total: Nutrition
    /// Which of today's foods have a number for each nutrient. Restaurant items, grocery products, custom foods,
    /// quick adds and foods logged before Tally tracked micronutrients have none.
    let coverage: MicronutrientCoverage

    @AppStorage(Micronutrient.caffeineLimitKey) private var caffeineLimit = Micronutrient.defaultCaffeineLimit

    var body: some View {
        NavigationStack {
            List {
                Section {
                    NutrientRow(nutrient: .caffeine, amount: total.amount(.caffeine) ?? 0, target: caffeineLimit,
                                coverage: coverage.label(.caffeine))
                    Stepper(value: $caffeineLimit, in: 50...1000, step: 25) {
                        LabeledContent("Daily limit", value: "\(Int(caffeineLimit)) mg")
                    }
                    .accessibilityIdentifier("nutrients.caffeineLimit")
                } header: {
                    Text("Caffeine")
                } footer: {
                    Text("The FDA puts 400 mg a day as an amount not generally linked to negative effects in healthy adults.")
                }
                ForEach([Micronutrient.Group.fats, .vitamins, .minerals]) { group in
                    Section(group.rawValue) {
                        ForEach(Micronutrient.allCases.filter { $0.group == group }) { m in
                            NutrientRow(nutrient: m, amount: total.amount(m) ?? 0, target: m.dailyValue,
                                        coverage: coverage.label(m))
                        }
                    }
                }
                Section {
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Targets are the Daily Values on US nutrition labels. Saturated fat and cholesterol are limits to stay under.")
                        if Micronutrient.allCases.contains(where: { !coverage.isComplete($0) }) {
                            Text("\"Data for 2 of 5 foods\": the other foods have no number for that nutrient, so its total may be low. Restaurant items only have caffeine. Grocery products have what their label lists, rounded the way labels are. Drinks without a published caffeine number use USDA's average for that kind of drink, so treat them as estimates. Custom foods have what you enter; quick adds have none.")
                                .accessibilityIdentifier("nutrients.missingData")
                        }
                    }
                }
            }
            .navigationTitle("Nutrients")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }
}

/// "Vitamin C  45 / 90 mg  50%" over a bar.
private struct NutrientRow: View {
    let nutrient: Micronutrient
    let amount: Double
    let target: Double?
    /// "Data for 2 of 5 foods" when some of today's foods have no number for this nutrient.
    var coverage: String?

    var body: some View {
        let fraction = target.map { $0 > 0 ? amount / $0 : 0 } ?? 0
        let over = nutrient.isLimit && fraction > 1
        VStack(spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(nutrient.name).font(.subheadline.weight(.semibold))
                Spacer(minLength: 8)
                Text(target.map { "\(nutrient.format(amount)) / \(nutrient.format($0))" } ?? nutrient.format(amount))
                    .font(.subheadline).foregroundStyle(.secondary)
                if target != nil {
                    Text(fraction > 0 && fraction < 0.005 ? "<1%" : "\(Int((fraction * 100).rounded()))%")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(over ? Theme.over : .primary)
                        .frame(minWidth: 44, alignment: .trailing)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .monospacedDigit()
            if target != nil {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Theme.track)
                        Capsule().fill(over ? Theme.over : Theme.accent)
                            .frame(width: fraction > 0 ? max(6, geo.size.width * min(1, fraction)) : 0)
                    }
                }
                .frame(height: 6)
            }
            if let coverage {
                Text(coverage)
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel((target.map { "\(nutrient.name), \(nutrient.format(amount)) of \(nutrient.format($0)), \(Int((fraction * 100).rounded())) percent" }
                             ?? "\(nutrient.name), \(nutrient.format(amount))") + (coverage.map { ". \($0)" } ?? ""))
    }
}
