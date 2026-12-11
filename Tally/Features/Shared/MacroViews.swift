import SwiftUI

/// A meal's totals in four columns: kcal, then protein, carbs and fat with their color dots,
/// and a bar under them showing where the calories come from.
struct MealTotals: View {
    let total: Nutrition

    var body: some View {
        VStack(spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                column("\(Int(total.kcal.rounded()).formatted())", "kcal", nil)
                column(grams(total.protein), "Protein", Theme.protein)
                column(grams(total.carbs), "Carbs", Theme.carbs)
                column(grams(total.fat), "Fat", Theme.fat)
            }
            MacroSplitBar(nutrition: total)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(Int(total.kcal.rounded())) calories, \(MacroChips.spoken(total))")
    }

    private func column(_ value: String, _ label: String, _ dot: Color?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.system(.title3, design: .rounded).weight(.semibold))
                .monospacedDigit()
                .contentTransition(.numericText())
            HStack(spacing: 4) {
                if let dot { Circle().fill(dot).frame(width: 6, height: 6) }
                Text(label).font(.caption).foregroundStyle(.secondary)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func grams(_ g: Double) -> String { "\(Int(g.rounded()))g" }
}

/// Protein, carbs and fat as shares of their calories (4, 4 and 9 kcal a gram), in the macro colors.
struct MacroSplitBar: View {
    let nutrition: Nutrition
    var height: CGFloat = 6

    var body: some View {
        let parts = [(nutrition.protein * 4, Theme.protein), (nutrition.carbs * 4, Theme.carbs),
                     (nutrition.fat * 9, Theme.fat)].filter { $0.0 > 0 }
        let sum = parts.reduce(0) { $0 + $1.0 }
        GeometryReader { geo in
            let gaps = CGFloat(max(parts.count - 1, 0)) * 2
            HStack(spacing: 2) {
                if sum == 0 {
                    Capsule().fill(Theme.track)
                } else {
                    ForEach(parts.indices, id: \.self) { i in
                        Capsule()
                            .fill(parts[i].1)
                            .frame(width: max(height, (geo.size.width - gaps) * parts[i].0 / sum))
                    }
                }
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// "● 30g ● 4g ● 8g" for a food: protein, carbs and fat grams after dots in their colors.
struct MacroChips: View {
    let nutrition: Nutrition

    var body: some View {
        HStack(spacing: 8) {
            chip(nutrition.protein, Theme.protein)
            chip(nutrition.carbs, Theme.carbs)
            chip(nutrition.fat, Theme.fat)
        }
        .font(.caption)
        .monospacedDigit()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.spoken(nutrition))
    }

    private func chip(_ grams: Double, _ color: Color) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text("\(Int(grams.rounded()))g").foregroundStyle(Color(white: 0.75))
        }
        .fixedSize()
    }

    /// "30 grams protein, 4 grams carbs, 8 grams fat"
    static func spoken(_ n: Nutrition) -> String {
        "\(Int(n.protein.rounded())) grams protein, \(Int(n.carbs.rounded())) grams carbs, "
            + "\(Int(n.fat.rounded())) grams fat"
    }
}

#Preview {
    let meal = Nutrition(kcal: 612, protein: 38, carbs: 64, fat: 21)
    VStack(alignment: .leading, spacing: 20) {
        MealTotals(total: meal)
        MacroChips(nutrition: Nutrition(kcal: 166, protein: 6, carbs: 28, fat: 4))
        MacroSplitBar(nutrition: .zero)
    }
    .padding()
    .background(Theme.card)
    .preferredColorScheme(.dark)
}
