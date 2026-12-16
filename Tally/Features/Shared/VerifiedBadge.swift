import SwiftUI

/// The green check mark on verified foods: numbers checked by hand against a second source (see
/// `FoodDatabase.isVerified`).
struct VerifiedBadge: View {
    var size: Font = .caption

    var body: some View {
        Image(systemName: "checkmark.seal.fill")
            .font(size)
            .foregroundStyle(Theme.accent)
            .accessibilityLabel("Verified")
    }
}
