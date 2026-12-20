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
                .tint(.white)
                .background {
                    HealthSyncDriver()
                    WidgetDriver()
                    NotificationDriver()
                    ShortcutsDriver()
                    FoodRefreshDriver()
                }
                .environment(health)
        }
        .modelContainer(diary)
        .backgroundTask(.appRefresh(BackgroundRefresh.id)) {
            await BackgroundRefresh.run()
        }
    }
}
