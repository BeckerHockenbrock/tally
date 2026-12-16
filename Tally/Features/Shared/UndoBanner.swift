import SwiftUI

/// "Added Cottage cheese to Dinner · Undo", floating above the bottom edge for a few seconds.
struct UndoBanner: View {
    let text: String
    var undoIdentifier = "undo"
    var undo: () -> Void

    /// How long the banner stays up: time enough to Undo.
    static let duration: Duration = .seconds(6)

    var body: some View {
        HStack {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.accent)
            Text(text).font(.subheadline).lineLimit(2)
            Spacer(minLength: 8)
            Button("Undo", action: undo)
                .font(.subheadline.weight(.semibold))
                .accessibilityIdentifier(undoIdentifier)
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .shadow(color: .black.opacity(0.15), radius: 10, y: 4)
        .padding(.horizontal).padding(.bottom, 8)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}
