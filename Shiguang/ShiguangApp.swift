import SwiftUI
import UserNotifications

extension Notification.Name {
    static let shiguangOpenOnThisDay = Notification.Name("shiguang.openOnThisDay")
}

final class AppNotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = AppNotificationDelegate()

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let link = response.notification.request.content.userInfo["deepLink"] as? String
        if link == "shiguang://onthisday" {
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .shiguangOpenOnThisDay, object: nil)
            }
        }
        completionHandler()
    }
}

@main
struct ShiguangApp: App {
    @StateObject private var photoService = PhotoLibraryService()
    @StateObject private var settingsStore = SettingsStore()
    @StateObject private var statsStore = StatsStore()
    @StateObject private var seenStore = SeenHistoryStore()
    @StateObject private var trashStore = PendingTrashStore()
    @StateObject private var resumeStore = ResumeSessionStore()
    @StateObject private var flightPackService = FlightPackService()

    init() {
        AudioSessionService.configureAmbient()
        UNUserNotificationCenter.current().delegate = AppNotificationDelegate.shared
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(photoService)
                .environmentObject(settingsStore)
                .environmentObject(statsStore)
                .environmentObject(seenStore)
                .environmentObject(trashStore)
                .environmentObject(resumeStore)
                .environmentObject(flightPackService)
                .preferredColorScheme(.dark)
        }
    }
}
