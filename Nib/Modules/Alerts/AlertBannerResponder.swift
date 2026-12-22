import Foundation
import UserNotifications

/// Puts Open and Remove on Nib's macOS notifications and passes the choice on. Clicking the
/// notification itself opens the app too.
final class AlertBannerResponder: NSObject, UNUserNotificationCenterDelegate {
    enum Choice: Sendable { case open, remove }

    nonisolated private static let openAction = "nib.open"
    nonisolated private static let removeAction = "nib.remove"
    private static let withApp = "nib.alert.open"
    private static let withoutApp = "nib.alert"

    private var onChoice: ((UUID, Choice) -> Void)?

    static func category(canOpen: Bool) -> String { canOpen ? withApp : withoutApp }

    func install(onChoice: @escaping (UUID, Choice) -> Void) {
        self.onChoice = onChoice
        guard PermissionService.canUseNotifications else { return }
        let open = UNNotificationAction(identifier: Self.openAction, title: "Open app", options: [])
        let remove = UNNotificationAction(identifier: Self.removeAction, title: "Remove", options: [])
        let center = UNUserNotificationCenter.current()
        center.setNotificationCategories([
            UNNotificationCategory(identifier: Self.withApp, actions: [open, remove], intentIdentifiers: []),
            UNNotificationCategory(identifier: Self.withoutApp, actions: [remove], intentIdentifiers: []),
        ])
        center.delegate = self
    }

    /// Takes notifications out of Notification Centre.
    static func withdraw(_ ids: [UUID]) {
        guard PermissionService.canUseNotifications, !ids.isEmpty else { return }
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ids.map(\.uuidString))
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let id = UUID(uuidString: response.notification.request.identifier)
        let choice: Choice? = switch response.actionIdentifier {
        case Self.openAction, UNNotificationDefaultActionIdentifier: .open
        case Self.removeAction: .remove
        default: nil
        }
        if let id, let choice {
            Task { @MainActor in self.onChoice?(id, choice) }
        }
        completionHandler()
    }
}
