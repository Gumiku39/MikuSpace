import SwiftUI

@main
struct MikuSpaceApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var store = SpaceStore(directory: URL.applicationSupportDirectory
        .appendingPathComponent("MikuSpace", isDirectory: true))
    @State private var homeBackground = HomeBackgroundStore(directory: URL.applicationSupportDirectory
        .appendingPathComponent("MikuSpace", isDirectory: true))

    var body: some Scene {
        WindowGroup {
            NavigationStack {
                HomeView()
            }
            .environment(store)
            .environment(homeBackground)
            .preferredColorScheme(.dark)
            .tint(SpaceStyle.accent)
            .task { await store.load() }
            .task { await homeBackground.load() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active, store.hasLoaded, !store.loadFailed {
                    store.notifications.update(from: store.data)
                    Task { await store.refreshWidget() }
                }
            }
        }
    }
}
