import AppKit
@preconcurrency import UserNotifications
import KwotabarCore

/// Sends Kwotabar's notifications. Clicking one opens the matching popover (Claude or Codex).
@MainActor
final class Notifier: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    @Published private(set) var authorization: UNAuthorizationStatus = .notDetermined
    /// Called with the alert's id, e.g. "codexWeekly75".
    var onClick: ((String) -> Void)?

    /// Notifications only work from inside the .app bundle.
    private var center: UNUserNotificationCenter? {
        Bundle.main.bundleURL.pathExtension == "app" ? .current() : nil
    }

    /// Asks once, on first launch.
    func requestAuthorizationIfNeeded() {
        guard let center else { return }
        center.delegate = self
        Task {
            let status = await center.notificationSettings().authorizationStatus
            authorization = status
            if status == .notDetermined {
                _ = try? await center.requestAuthorization(options: [.alert, .sound])
                refreshAuthorization()
            }
        }
    }

    func refreshAuthorization() {
        guard let center else { return }
        Task { authorization = await center.notificationSettings().authorizationStatus }
    }

    func post(_ alert: Alert) {
        guard let center else { return }
        let content = UNMutableNotificationContent()
        content.title = alert.title
        content.body = alert.body
        content.sound = .default
        let request = UNNotificationRequest(identifier: "\(alert.id.rawValue)-\(Int(Date().timeIntervalSince1970))",
                                            content: content, trigger: nil)
        center.add(request)
    }

    func openSystemSettings() {
        let id = Bundle.main.bundleIdentifier ?? "com.kwotabar.Kwotabar"
        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(id)") {
            NSWorkspace.shared.open(url)
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let id = response.notification.request.identifier
        Task { @MainActor in self.onClick?(id) }
        completionHandler()
    }
}
