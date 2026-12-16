import SwiftUI

/// Tally's look: flat dark slate, with thin lines between sections instead of cards. Colors come from `Palette`,
/// which the widgets share; color only where it carries meaning (macros, going over).
enum Theme {
    // MARK: Surfaces

    static let background = Palette.slate
    /// Small things sitting on the background: icon tiles, chips.
    static let card = Palette.raised
    /// Buttons and pills.
    static let raised = Palette.raised
    /// The empty part of a ring or bar.
    static let track = Palette.track
    static let hairline = Palette.line

    // MARK: Color

    /// Calories eaten: rings, the week strip.
    static let accent = Palette.white
    static let protein = Palette.yellow
    static let carbs = Palette.blue
    static let fat = Palette.pink
    /// Over the goal, active calories and the streak flame.
    static let over = Palette.orange
    static let active = over
    /// Resting calories in the Expenditure ring, and a goal shown as a ring.
    static let neutral = Palette.gray
}

/// A thin line between sections, like a list separator.
struct Hairline: View {
    var body: some View {
        Theme.hairline
            .frame(height: 0.5)
            .accessibilityHidden(true)
    }
}

extension View {
    /// A section of a screen: flat, with a thin line under it.
    func card(padding: CGFloat = 16) -> some View {
        self.padding(.vertical, padding)
            .padding(.horizontal, 4)
            .overlay(alignment: .bottom) { Hairline() }
    }
}

/// The main action on a screen: a white pill with slate text.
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
                .foregroundStyle(isEnabled ? Theme.background : Palette.gray)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(isEnabled ? Palette.white : Theme.raised, in: Capsule())
                .opacity(configuration.isPressed ? 0.75 : 1)
                .scaleEffect(configuration.isPressed ? 0.97 : 1)
                .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
        }
    }
}

extension ButtonStyle where Self == PrimaryButtonStyle {
    static var primary: PrimaryButtonStyle { PrimaryButtonStyle() }
}

/// A small gray capsule.
struct PillButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Palette.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(Theme.raised, in: Capsule())
            .opacity(configuration.isPressed ? 0.6 : 1)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == PillButtonStyle {
    static var pill: PillButtonStyle { PillButtonStyle() }
}

/// A Form on the app's background: no gray rows behind the content. Use in place of `Form`.
struct FlatForm<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        Form {
            Group { content }
                .listRowBackground(Color.clear)
                .listRowSeparatorTint(Theme.hairline)
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background)
    }
}

/// A List on the app's background, like `FlatForm`.
struct FlatList<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        List {
            Group { content }
                .listRowBackground(Color.clear)
                .listRowSeparatorTint(Theme.hairline)
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background)
    }
}
