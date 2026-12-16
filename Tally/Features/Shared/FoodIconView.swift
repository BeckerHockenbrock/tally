import SwiftUI

/// A food's black-and-white line icon on a gray tile (see `FoodIcons`). Chain items without a specific icon show
/// the chain's initial instead.
struct FoodIconView: View {
    let key: String
    /// The chain or brand, for the initial when `key` is `FoodIcons.chain`.
    var brand: String? = nil
    var size: CGFloat = 36

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                .fill(Theme.raised)
            if key == FoodIcons.chain, let initial = brand?.first(where: { $0.isLetter || $0.isNumber }) {
                Text(String(initial).uppercased())
                    .font(.system(size: size * 0.44, weight: .semibold, design: .rounded))
                    .foregroundStyle(Palette.white)
            } else {
                Image("food.\(key == FoodIcons.chain ? FoodIcons.food : key)")
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(Palette.white)
                    .padding(size * 0.2)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// A logged or saved meal: its first foods' icons, overlapped.
struct FoodIconStack: View {
    let keys: [String]
    var size: CGFloat = 36

    var body: some View {
        let shown = Array(keys.prefix(3))
        let small = size * 0.72
        ZStack(alignment: .topLeading) {
            ForEach(Array(shown.enumerated().reversed()), id: \.offset) { i, key in
                FoodIconView(key: key, size: small)
                    .overlay {
                        RoundedRectangle(cornerRadius: small * 0.28, style: .continuous)
                            .stroke(Theme.card, lineWidth: 2)
                    }
                    .offset(x: CGFloat(i) * (size - small) / CGFloat(max(shown.count - 1, 1)),
                            y: CGFloat(i) * (size - small) / CGFloat(max(shown.count - 1, 1)))
            }
        }
        .frame(width: size, height: size, alignment: .topLeading)
        .accessibilityHidden(true)
    }
}

#Preview {
    VStack(spacing: 12) {
        HStack {
            ForEach(["apple", "steak", "coffee", "rice", "fries", "quick"], id: \.self) { FoodIconView(key: $0) }
        }
        HStack {
            FoodIconView(key: FoodIcons.chain, brand: "Chick-fil-A")
            FoodIconStack(keys: ["burrito", "rice", "beans"])
        }
    }
    .padding()
    .background(Theme.card)
    .preferredColorScheme(.dark)
}
