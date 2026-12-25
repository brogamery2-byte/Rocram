import RocramCore
import SwiftUI

@main
struct RocramApp: App {
    @StateObject private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .preferredColorScheme(.dark)
                .tint(RocramTheme.accent)
                .onChange(of: scenePhase) { _, newPhase in
                    if newPhase == .active {
                        model.refreshOnForeground()
                    }
                }
        }
    }
}
