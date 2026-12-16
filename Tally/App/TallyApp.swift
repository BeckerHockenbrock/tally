import SwiftUI
import SwiftData

@main
struct TallyApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var health = AppleHealth.shared
    private let diary = DiaryStore.shared

    var body: some Scene {
        WindowGroup {
            RootView()
                .preferredColorScheme(.dark)
                .tint(Palette.white)
                .background {
                    HealthSyncDriver()
                    WidgetDriver()
                    NotificationDriver()
                    FoodRefreshDriver()
                }
                .environment(health)
        }
        .modelContainer(diary)
    }
}
