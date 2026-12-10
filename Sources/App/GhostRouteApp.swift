import SwiftUI

@main
struct GhostRouteApp: App {
    @StateObject private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .preferredColorScheme(.dark)
                .onAppear {
                    model.onAppear()
                }
                .onChange(of: scenePhase) { _, phase in
                    model.onScenePhase(phase)
                }
        }
    }
}
