import AppIntents
import CoreSpotlight
import SwiftData
import SwiftUI

/// The phrases Siri knows without any setup. iOS allows at most 10 App Shortcuts; every phrase names the app.
struct TallyShortcuts: AppShortcutsProvider {
    static let shortcutTileColor: ShortcutTileColor = .grayBlue

    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: DescribeMealIntent(), phrases: [
            "Log what I ate in \(.applicationName)",
            "Tell \(.applicationName) what I ate",
            "Log food in \(.applicationName)",
            "Log food with \(.applicationName)",
            "Add food to \(.applicationName)",
            "Log a meal in \(.applicationName)",
            "Track food in \(.applicationName)",
            "Log \(\.$meal) in \(.applicationName)",
            "Log my \(\.$meal) in \(.applicationName)",
            "Add to \(\.$meal) in \(.applicationName)",
            "I ate something in \(.applicationName)",
        ], shortTitle: "Log What I Ate", systemImageName: "text.bubble")

        // Your own foods by name ("Log banana in Tally"); Siri learns them from `FoodEntityQuery.suggestedEntities`.
        AppShortcut(intent: LogFoodIntent(), phrases: [
            "Log \(\.$food) in \(.applicationName)",
            "Log a \(\.$food) in \(.applicationName)",
            "Log an \(\.$food) in \(.applicationName)",
            "Add \(\.$food) to \(.applicationName)",
            "Add a \(\.$food) to \(.applicationName)",
            "Log \(\.$food) with \(.applicationName)",
            "Track \(\.$food) in \(.applicationName)",
            "I had \(\.$food) in \(.applicationName)",
            "I had a \(\.$food) in \(.applicationName)",
        ], shortTitle: "Log Food", systemImageName: "fork.knife")

        AppShortcut(intent: LogSavedMealIntent(), phrases: [
            "Log \(\.$savedMeal) in \(.applicationName)",
            "Log my \(\.$savedMeal) in \(.applicationName)",
            "Log a saved meal in \(.applicationName)",
        ], shortTitle: "Log Saved Meal", systemImageName: "square.stack.3d.up")

        AppShortcut(intent: QuickAddIntent(), phrases: [
            "Quick add in \(.applicationName)",
            "Add calories to \(\.$meal) in \(.applicationName)",
            "Add calories in \(.applicationName)",
        ], shortTitle: "Quick Add", systemImageName: "bolt")

        AppShortcut(intent: CopyMealIntent(), phrases: [
            "Log yesterday's \(\.$meal) again in \(.applicationName)",
            "Copy yesterday's \(\.$meal) in \(.applicationName)",
            "Same \(\.$meal) as yesterday in \(.applicationName)",
        ], shortTitle: "Copy Yesterday's Meal", systemImageName: "doc.on.doc")

        AppShortcut(intent: CaloriesLeftIntent(), phrases: [
            "How many calories do I have left in \(.applicationName)",
            "Calories left in \(.applicationName)",
            "What's left today in \(.applicationName)",
        ], shortTitle: "Calories Left", systemImageName: "chart.pie")

        AppShortcut(intent: DaySummaryIntent(), phrases: [
            "What have I eaten today in \(.applicationName)",
            "Today's summary in \(.applicationName)",
            "What did I eat today in \(.applicationName)",
        ], shortTitle: "Today's Summary", systemImageName: "list.bullet")

        AppShortcut(intent: LogWeightIntent(), phrases: [
            "Log my weight in \(.applicationName)",
            "Log a weigh-in in \(.applicationName)",
            "Record my weight in \(.applicationName)",
        ], shortTitle: "Log Weight", systemImageName: "scalemass")

        AppShortcut(intent: UndoLastLogIntent(), phrases: [
            "Undo my last \(.applicationName) log",
            "Undo last log in \(.applicationName)",
            "Remove what I just logged in \(.applicationName)",
        ], shortTitle: "Undo Last Log", systemImageName: "arrow.uturn.backward")

        AppShortcut(intent: OpenTallyIntent(.scan), phrases: [
            "Scan a barcode in \(.applicationName)",
            "Scan food in \(.applicationName)",
        ], shortTitle: "Scan Barcode", systemImageName: "barcode.viewfinder")
    }
}

/// Keeps Siri and Spotlight in step with your foods and saved meals: Siri relearns the saved-meal names in its
/// phrases, and Spotlight lists the foods you've logged and your saved meals.
struct ShortcutsDriver: View {
    @Environment(\.modelContext) private var context
    @Query private var saved: [SavedMeal]
    @Query private var foods: [UserFood]

    var body: some View {
        Color.clear
            .task(id: fingerprint) {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { return }
                TallyShortcuts.updateAppShortcutParameters()
                await SpotlightIndex.update(meals: saved.map(SavedMealEntity.init),
                                            foods: foods.map { FoodEntity($0.detail.summary) })
            }
    }

    private var fingerprint: Int {
        var h = Hasher()
        for m in saved { h.combine(m.id); h.combine(m.name); h.combine(m.itemsData) }
        for f in foods { h.combine(f.sourceID); h.combine(f.name); h.combine(f.favorite) }
        return h.finalize()
    }
}

enum SpotlightIndex {
    /// Replaces what's indexed with the current foods and saved meals.
    static func update(meals: [SavedMealEntity], foods: [FoodEntity]) async {
        let index = CSSearchableIndex.default()
        do {
            try await index.deleteAppEntities(ofType: SavedMealEntity.self)
            try await index.deleteAppEntities(ofType: FoodEntity.self)
            try await index.indexAppEntities(meals)
            try await index.indexAppEntities(foods)
        } catch {
            print("SpotlightIndex: couldn't index: \(error)")
        }
    }
}
