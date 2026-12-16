import SwiftUI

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
            Text("\(Int(grams.rounded()))g").foregroundStyle(Palette.white.opacity(0.8))
                .contentTransition(.numericText())
                .animation(.snappy, value: grams)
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
    MacroChips(nutrition: Nutrition(kcal: 166, protein: 6, carbs: 28, fat: 4))
        .padding()
        .background(Theme.card)
        .preferredColorScheme(.dark)
}
