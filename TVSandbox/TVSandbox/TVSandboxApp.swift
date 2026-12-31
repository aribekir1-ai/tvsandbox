import SwiftUI

@main
struct TVSandboxApp: App {
    @StateObject private var store = SandboxStore()
    @StateObject private var broker = PermissionBroker()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .environmentObject(broker)
        }
    }
}
