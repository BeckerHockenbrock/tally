import SwiftUI

/// Colors for views outside the main app screens (Siri snippets), matching `Theme`: black and grays, with color
/// only where it means something. Lime is calories; yellow, teal and purple are protein, carbs and fat; orange is over.
enum Palette {
    static let slate = Color.black
    /// A little lighter than the background: icon tiles, pills.
    static let raised = Color(white: 0.18)
    /// The empty part of a ring or bar.
    static let track = Color(white: 0.2)
    /// Thin lines between things.
    static let line = Color(white: 0.22)

    static let white = Color.white
    /// Secondary text and icons.
    static let gray = Color(white: 0.6)
    static let lime = Color(red: 0.78, green: 0.96, blue: 0.29)
    static let yellow = Color(red: 1.0, green: 0.78, blue: 0.24)
    static let blue = Color(red: 0.31, green: 0.82, blue: 0.77)
    static let pink = Color(red: 0.72, green: 0.55, blue: 1.0)
    static let orange = Color(red: 1.0, green: 0.54, blue: 0.24)
}
