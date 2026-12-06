import SwiftUI
import SwiftData

@main
struct TallyApp: App {
    @State private var health = AppleHealth()

    var body: some Scene {
        WindowGroup {
            TodayView()
                .background { HealthSyncDriver() }
                .environment(health)
        }
        .modelContainer(for: [LogEntry.self, UserFood.self, SavedMeal.self])
    }
}
