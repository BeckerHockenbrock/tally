import SwiftUI

/// Tally's one palette, shared by the app and the widgets: dark slate and grays, with soft colors only where they
/// mean something. White is calories; yellow, blue and pink are protein, carbs and fat; orange is over.
enum Palette {
    static let slate = Color(red: 0.137, green: 0.149, blue: 0.157)
    /// A little lighter than the background: icon tiles, pills.
    static let raised = Color(red: 0.2, green: 0.216, blue: 0.227)
    /// The empty part of a ring or bar.
    static let track = Color(red: 0.227, green: 0.243, blue: 0.251)
    /// Thin lines between things.
    static let line = Color(red: 0.29, green: 0.306, blue: 0.314)
    /// The floating tab bar, and the tab you're on.
    static let bar = Color(red: 0.18, green: 0.194, blue: 0.204)
    static let barSelected = Color(red: 0.278, green: 0.298, blue: 0.31)

    static let white = Color(red: 0.965, green: 0.965, blue: 0.957)
    /// Secondary text and icons.
    static let gray = Color(red: 0.624, green: 0.64, blue: 0.651)
    static let yellow = Color(red: 0.98, green: 0.82, blue: 0.42)
    static let blue = Color(red: 0.482, green: 0.749, blue: 0.957)
    static let pink = Color(red: 0.957, green: 0.576, blue: 0.69)
    static let orange = Color(red: 0.98, green: 0.584, blue: 0.4)
}
