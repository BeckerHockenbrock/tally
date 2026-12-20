import SwiftUI

/// Tally's look: black and grays, with color only where it carries meaning (rings, macro dots, the streak flame).
enum Theme {
    // MARK: Grays

    static let background = Color.black
    /// Cards on the black background (iOS dark mode's grouped cell gray).
    static let card = Color(white: 0.11)
    /// Pills and buttons sitting on a card.
    static let raised = Color(white: 0.18)
    /// The empty part of a ring.
    static let track = Color(white: 0.2)
    static let hairline = Color(white: 0.22)

    // MARK: Color

    /// Calories eaten: rings, the week strip. Soft white, so color stays for the macros.
    static let accent = Color(white: 0.96)
    /// The calorie ring's stroke: brighter at the leading end, like a light catching it.
    static let accentGradient = AngularGradient(colors: [Color(white: 0.72), Color(white: 0.98)],
                                                center: .center, startAngle: .degrees(0), endAngle: .degrees(360))
    static let protein = Color(red: 1.0, green: 0.78, blue: 0.24)
    static let carbs = Color(red: 0.31, green: 0.82, blue: 0.77)
    static let fat = Color(red: 0.72, green: 0.55, blue: 1.0)
    /// Over the goal, active calories and the streak flame.
    static let over = Color(red: 1.0, green: 0.54, blue: 0.24)
    static let active = over
    /// Resting calories in the Expenditure ring, and a goal shown as a ring.
    static let neutral = Color(white: 0.85)
}

extension View {
    /// A rounded dark-gray card.
    func card(padding: CGFloat = 16, radius: CGFloat = 22) -> some View {
        self.padding(padding)
            .cardBackground(radius: radius)
    }

    /// The card surface alone: dark gray with a faint light edge, so it lifts off the black.
    func cardBackground(radius: CGFloat = 22) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return self
            .background(Theme.card, in: shape)
            .overlay(shape.strokeBorder(Color.white.opacity(0.06), lineWidth: 0.5))
    }
}

/// The main action on a screen: a white pill with black text.
struct PrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Label(configuration: configuration)
    }

    private struct Label: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .font(.headline)
                .foregroundStyle(isEnabled ? Color.black : Color(white: 0.45))
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(isEnabled ? Color.white : Theme.raised, in: Capsule())
                .opacity(configuration.isPressed ? 0.8 : 1)
                .scaleEffect(configuration.isPressed ? 0.96 : 1)
                .animation(.spring(response: 0.3, dampingFraction: 1), value: configuration.isPressed)
        }
    }
}

extension ButtonStyle where Self == PrimaryButtonStyle {
    static var primary: PrimaryButtonStyle { PrimaryButtonStyle() }
}

/// A small gray capsule, like Log on a meal card.
struct PillButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(Theme.raised, in: Capsule())
            .opacity(configuration.isPressed ? 0.7 : 1)
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.spring(response: 0.3, dampingFraction: 1), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == PillButtonStyle {
    static var pill: PillButtonStyle { PillButtonStyle() }
}

/// A tappable card: it gives a little under your finger the moment you press, and springs back.
struct CardButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .brightness(configuration.isPressed ? 0.03 : 0)
            .animation(.spring(response: 0.3, dampingFraction: 1), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == CardButtonStyle {
    static var card: CardButtonStyle { CardButtonStyle() }
}
