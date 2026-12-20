import SwiftUI

/// The check-mark seal on verified foods: numbers checked by hand against a second source (see
/// `FoodDatabase.isVerified`).
struct VerifiedBadge: View {
    var size: Font = .caption

    var body: some View {
        Image(systemName: "checkmark.seal.fill")
            .font(size)
            .foregroundStyle(Color(white: 0.85))
            .accessibilityLabel("Verified")
    }
}
