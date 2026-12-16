import SwiftUI
import SwiftData

@main
struct TallyApp: App {
    @State private var health = AppleHealth()
    private let diary = DiaryStore.container()

    var body: some Scene {
        WindowGroup {
            RootView()
                .preferredColorScheme(.dark)
                .tint(Palette.white)
                .background {
                    HealthSyncDriver()
                    WidgetDriver()
                    FoodRefreshDriver()
                }
                .environment(health)
        }
        .modelContainer(diary)
    }
}
