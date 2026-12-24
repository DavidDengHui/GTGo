import UIKit
import UserNotifications

final class SideloadNotificationCenter: NSObject, UNUserNotificationCenterDelegate {
    static let shared = SideloadNotificationCenter()

    func configure() {
        UNUserNotificationCenter.current().delegate = self
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let userInfo = response.notification.request.content.userInfo
        let bundleID = userInfo["bundleID"] as? String
        Task { @MainActor in
            if bundleID == nil || response.actionIdentifier == UNNotificationDefaultActionIdentifier {
                AppRouter.shared.enqueue(.renewSideload(bundleID: bundleID))
            }
        }
        completionHandler()
    }
}
