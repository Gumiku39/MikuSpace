import SwiftUI

@main
struct MikuSpaceApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var store = SpaceStore(directory: URL.applicationSupportDirectory
        .appendingPathComponent("MikuSpace", isDirectory: true))

    var body: some Scene {
        WindowGroup {
            NavigationStack {
                HomeView()
            }
            .environment(store)
            .preferredColorScheme(.dark)
            .tint(SpaceStyle.accent)
            .task { await store.load() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active, store.hasLoaded, !store.loadFailed {
                    store.notifications.update(from: store.data)
                    Task { await store.refreshWidget() }
                }
            }
        }
    }
}
