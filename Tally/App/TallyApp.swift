import SwiftUI
import SwiftData

@main
struct TallyApp: App {
    @State private var health = AppleHealth()
    private let diary = DiaryStore.container()

    var body: some Scene {
        WindowGroup {
            TodayView()
                .background {
                    HealthSyncDriver()
                    WidgetDriver()
                }
                .environment(health)
        }
        .modelContainer(diary)
    }
}
