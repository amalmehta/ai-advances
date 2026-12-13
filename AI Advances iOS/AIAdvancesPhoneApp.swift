import SwiftUI
import BackgroundTasks

/// The iPhone app: the same pages and data as the Mac app, in tabs.
@main
struct AIAdvancesPhoneApp: App {
    @State private var store = DataStore()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            PhoneContentView()
                .environment(store)
                .task { await store.start() }
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active: Task { await store.becameActive() }
            case .background: MorningRefresh.schedule(lastRefresh: store.lastRefresh)
            default: break
            }
        }
        // iOS wakes the app in the background, usually overnight or before you tend to open it,
        // so the morning's data is often already there when you do.
        .backgroundTask(.appRefresh(MorningRefresh.identifier)) {
            await MorningRefresh.run(store)
        }
    }
}

enum MorningRefresh {
    /// Also listed under BGTaskSchedulerPermittedIdentifiers in Info.plist.
    static let identifier = "com.amalmehta.ai-advances.morning-refresh"

    static func schedule(lastRefresh: Date?) {
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        request.earliestBeginDate = MorningSchedule.nextBackgroundRefresh(lastRefresh: lastRefresh, now: Date())
        try? BGTaskScheduler.shared.submit(request)
    }

    @MainActor
    static func run(_ store: DataStore) async {
        if MorningSchedule.needsRefresh(lastRefresh: store.lastRefresh, now: Date()) {
            await store.refresh()
        }
        schedule(lastRefresh: store.lastRefresh)
    }
}
