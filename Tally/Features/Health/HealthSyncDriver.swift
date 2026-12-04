import SwiftUI
import SwiftData

/// Watches the diary and asks Apple Health to sync when it changes or the app comes to the front.
/// Watching a query catches every way food gets added, edited, copied, undone or deleted.
struct HealthSyncDriver: View {
    @Environment(AppleHealth.self) private var health
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var phase
    @Query private var recent: [LogEntry]

    init() {
        let start = HealthFood.windowStart()
        _recent = Query(filter: #Predicate<LogEntry> { $0.date >= start })
    }

    var body: some View {
        Color.clear
            .onChange(of: fingerprint, initial: true) {
                health.attach(context)
                health.requestSync()
            }
            .onChange(of: phase) { _, new in
                if new == .active { health.becameActive() }
            }
    }

    private var fingerprint: Int {
        var h = Hasher()
        for e in recent { h.combine(HealthFood.Entry(e)) }
        return h.finalize()
    }
}
