import Foundation
import UserNotifications

enum ReminderService {
    static let notificationIdentifier = "shiguang.onthisday.daily"
    static let deepLinkURLString = "shiguang://onthisday"

    @MainActor
    static func authorizationStatus() async -> UNAuthorizationStatus {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        return settings.authorizationStatus
    }

    @MainActor
    static func requestAndScheduleDaily(hour: Int, minute: Int) async -> Bool {
        let center = UNUserNotificationCenter.current()
        let initialStatus = await center.notificationSettings().authorizationStatus

        let finalStatus: UNAuthorizationStatus
        if initialStatus == .notDetermined {
            let granted = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
            guard granted else { return false }
            finalStatus = await center.notificationSettings().authorizationStatus
        } else {
            finalStatus = initialStatus
        }

        let isAllowed: Bool
        switch finalStatus {
        case .authorized, .provisional, .ephemeral:
            isAllowed = true
        default:
            isAllowed = false
        }

        guard isAllowed else { return false }
        do {
            try await scheduleDailyReminder(hour: hour, minute: minute)
            return true
        } catch {
            return false
        }
    }

    static func scheduleDailyReminder(hour: Int, minute: Int) async throws {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [notificationIdentifier])

        let content = UNMutableNotificationContent()
        content.title = "那年今日"
        content.body = "看看往年的今天留下了哪些瞬间，顺手整理几张照片。"
        content.sound = .default
        content.userInfo = ["deepLink": deepLinkURLString]

        var components = DateComponents()
        components.hour = min(23, max(0, hour))
        components.minute = min(59, max(0, minute))

        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: true)
        let request = UNNotificationRequest(
            identifier: notificationIdentifier,
            content: content,
            trigger: trigger
        )
        try await center.add(request)
    }

    static func cancelDailyReminder() {
        UNUserNotificationCenter.current()
            .removePendingNotificationRequests(withIdentifiers: [notificationIdentifier])
    }
}
