import AppIntents
import SwiftUI

/// Siri & Shortcuts, opened from Goals: what you can say, and a link to Tally's actions in Shortcuts.
struct SiriSettingsView: View {
    static let examples: [(phrase: String, icon: String)] = [
        ("Log what I ate in Tally", "text.bubble"),
        ("Log 5 eggs into Tally", "fork.knife"),
        ("Log my usual breakfast in Tally", "square.stack.3d.up"),
        ("Add calories to lunch in Tally", "bolt"),
        ("Log yesterday's lunch again in Tally", "doc.on.doc"),
        ("How many calories do I have left in Tally?", "chart.pie"),
        ("What have I eaten today in Tally?", "list.bullet"),
        ("Log my weight in Tally", "scalemass"),
        ("Undo my last Tally log", "arrow.uturn.backward"),
        ("Scan a barcode in Tally", "barcode.viewfinder"),
    ]

    /// On iOS 27.3 Siri takes any sentence that names Tally; before that, only the phrases above.
    static var footer: String {
        let anyWay = if #available(iOS 27.3, *) {
            "Or say it your own way, as long as you mention Tally: \u{201C}In Tally, I had two eggs and toast with butter for breakfast\u{201D}."
        } else {
            "After \u{201C}Log what I ate\u{201D}, say it however you like: \u{201C}two eggs and toast with butter for breakfast\u{201D}. Everyday foods and ones you've logged also work in one sentence, with an amount or without: \u{201C}log 2 bananas into Tally\u{201D}."
        }
        return anyWay + " Tally logs it right away and asks first only when it isn't sure of a food. While a food is open, ask Siri to \u{201C}log this to dinner\u{201D} or \u{201C}how much protein is in this\u{201D}."
    }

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
                Text(Self.footer)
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
