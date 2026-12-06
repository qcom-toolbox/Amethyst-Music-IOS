import SwiftUI

@main
struct AmethystMusicApp: App {
    @StateObject private var model = AppModel()

    init() {
        // iOS 15 has no scrollContentBackground(.hidden): clear the table backgrounds behind
        // List/Form so the app's theme colour shows through.
        if #unavailable(iOS 16.0) {
            UITableView.appearance().backgroundColor = .clear
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
        }
    }
}
