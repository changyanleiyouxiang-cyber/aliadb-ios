import SwiftUI

@main
struct AliADBApp: App {
    @StateObject private var store = AdbStore.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .preferredColorScheme(store.theme.isDark ? .dark : .light)
                .accentColor(Color(hex: store.theme.accent))
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active && store.autoReconnect && store.state != .connected && !store.address.isEmpty {
                Task { await store.connect(address: store.address) }
            }
        }
    }
}
