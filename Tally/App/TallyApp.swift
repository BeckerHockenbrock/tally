import SwiftUI
import SwiftData

@main
struct TallyApp: App {
    var body: some Scene {
        WindowGroup {
            TodayView()
        }
        .modelContainer(for: [LogEntry.self, UserFood.self, SavedMeal.self])
    }
}
