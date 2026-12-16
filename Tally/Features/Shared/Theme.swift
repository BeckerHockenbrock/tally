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

    /// Calories eaten: rings, the week strip.
    static let accent = Color(red: 0.78, green: 0.96, blue: 0.29)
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
            .background(Theme.card, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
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
                .opacity(configuration.isPressed ? 0.75 : 1)
                .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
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
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

extension ButtonStyle where Self == PillButtonStyle {
    static var pill: PillButtonStyle { PillButtonStyle() }
}
