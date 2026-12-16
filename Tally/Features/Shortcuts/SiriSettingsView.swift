import AppIntents
import SwiftUI

/// Siri & Shortcuts, opened from Goals: what you can say, and a link to Tally's actions in Shortcuts.
struct SiriSettingsView: View {
    static let examples: [(phrase: String, icon: String)] = [
        ("Log food to breakfast in Tally", "fork.knife"),
        ("Log my usual breakfast in Tally", "square.stack.3d.up"),
        ("Add calories to lunch in Tally", "bolt"),
        ("Log yesterday's lunch again in Tally", "doc.on.doc"),
        ("How many calories do I have left in Tally?", "chart.pie"),
        ("What have I eaten today in Tally?", "list.bullet"),
        ("Log my weight in Tally", "scalemass"),
        ("Undo my last Tally log", "arrow.uturn.backward"),
        ("Scan a barcode in Tally", "barcode.viewfinder"),
    ]

    var body: some View {
        Form {
            Section {
                ForEach(Self.examples, id: \.phrase) { example in
                    Label {
                        Text("“\(example.phrase)”").foregroundStyle(Palette.white)
                    } icon: {
                        Image(systemName: example.icon).foregroundStyle(Palette.gray)
                    }
                }
            } header: {
                Text("Say to Siri")
            } footer: {
                Text("Siri logs last time's amount of a food, to the meal for the time of day unless you name one. Your saved meals work by name.")
            }
            Section {
                ShortcutsLink()
                    .shortcutsLinkStyle(.automaticOutline)
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("siri.shortcutsLink")
            } footer: {
                Text("Every action is also in the Shortcuts app, for automations and the Action button.")
            }
        }
        .navigationTitle("Siri & Shortcuts")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Keys for the Siri tips, each shown until it's dismissed.
enum SiriTips {
    static let todayKey = "siri.tip.today"
    static let addFoodKey = "siri.tip.addFood"
}
