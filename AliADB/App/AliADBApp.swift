import SwiftUI

@main
struct AliADBApp: App {
    @StateObject private var store = AppStore.shared

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .preferredColorScheme(store.theme.isDark ? .dark : .light)
        }
    }
}
