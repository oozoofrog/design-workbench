import SwiftUI

@main
struct DesignWorkbenchStudioApp: App {
    @State private var store = StudioAppStore()

    var body: some Scene {
        WindowGroup {
            ContentView(store: store)
                .onOpenURL { url in
                    store.handleIncomingURL(url)
                }
        }
    }
}
