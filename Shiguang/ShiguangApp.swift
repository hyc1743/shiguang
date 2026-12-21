import SwiftUI

@main
struct ShiguangApp: App {
    @StateObject private var photoService = PhotoLibraryService()
    @StateObject private var settingsStore = SettingsStore()
    @StateObject private var statsStore = StatsStore()
    @StateObject private var seenStore = SeenHistoryStore()
    @StateObject private var trashStore = PendingTrashStore()

    init() {
        AudioSessionService.configureAmbient()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(photoService)
                .environmentObject(settingsStore)
                .environmentObject(statsStore)
                .environmentObject(seenStore)
                .environmentObject(trashStore)
                .preferredColorScheme(.dark)
        }
    }
}
