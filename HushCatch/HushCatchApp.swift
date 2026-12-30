import SwiftUI

@main
struct HushCatchApp: App {
    @StateObject private var store = FishingStore()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(store)
        }
    }
}
