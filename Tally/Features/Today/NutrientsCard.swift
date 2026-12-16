import SwiftUI

/// Today's front door to vitamins and minerals: the three nutrients furthest from their targets
/// (limits gone over first). Tap for the full Nutrients screen.
struct NutrientsCard: View {
    let highlights: [NutrientStatus]
    /// The day's foods, to tell "nothing logged" from "no data for these foods".
    let coverage: MicronutrientCoverage
    var open: () -> Void

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 6) {
                    Text("Nutrients").font(.subheadline.weight(.semibold))
                    if !highlights.isEmpty {
                        Text(highlights.contains(where: \.isOver) ? "To watch" : "Lowest today")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.bold)).foregroundStyle(.tertiary)
                }
                if highlights.isEmpty {
                    Text(emptyText).font(.caption).foregroundStyle(.secondary)
                } else {
                    HStack(alignment: .top, spacing: 14) {
                        ForEach(highlights) { NutrientGauge(status: $0) }
                        // Keep columns a third wide when fewer than three show.
                        ForEach(highlights.count..<3, id: \.self) { _ in Color.clear.frame(maxWidth: .infinity, maxHeight: 1) }
                    }
                }
            }
            .padding(.vertical, 14)
            .padding(.horizontal, 4)
            .overlay(alignment: .top) { Hairline() }
            .overlay(alignment: .bottom) { Hairline() }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Shows all vitamins and minerals")
        .accessibilityIdentifier("nutrientsCard")
    }

    private var emptyText: String {
        if coverage.foods == 0 { return "Vitamins and minerals from what you log show here." }
        // Restaurant items only have caffeine.
        if !Micronutrient.allCases.contains(where: { $0 != .caffeine && coverage.known($0) > 0 }) {
            return "No vitamin or mineral data for these foods."
        }
        return "Every vitamin and mineral target met."
    }
}

/// "Vitamin D  10%" over a thin bar.
private struct NutrientGauge: View {
    let status: NutrientStatus

    var body: some View {
        let color = status.isOver ? Theme.over : Theme.accent
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Text(status.nutrient.shortName)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                Text(status.percent)
                    .fontWeight(.semibold)
                    .foregroundStyle(status.isOver ? Theme.over : .primary)
                    .monospacedDigit()
            }
            .font(.caption)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.track)
                    Capsule().fill(color)
                        .frame(width: status.fraction > 0 ? max(4, geo.size.width * min(1, status.fraction)) : 0)
                }
            }
            .frame(height: 4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(status.nutrient.name), \(status.percent) of \(status.nutrient.isLimit ? "limit" : "daily value")")
    }
}

#Preview {
    VStack(spacing: 12) {
        NutrientsCard(highlights: [
            NutrientStatus(nutrient: .vitaminD, amount: 2, target: 20),
            NutrientStatus(nutrient: .potassium, amount: 1900, target: 4700),
            NutrientStatus(nutrient: .iron, amount: 9, target: 18),
        ], coverage: MicronutrientCoverage([[1114: 1]])) {}
        NutrientsCard(highlights: [NutrientStatus(nutrient: .saturatedFat, amount: 26, target: 20)], coverage: MicronutrientCoverage([[1258: 1]])) {}
        NutrientsCard(highlights: [], coverage: MicronutrientCoverage()) {}
    }
    .padding()
    .background(Theme.background)
    .preferredColorScheme(.dark)
}
