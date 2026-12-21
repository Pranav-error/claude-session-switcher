import Foundation
import UserNotifications

final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    var onClick: ((String) -> Void)?
    private(set) var authorization = "unknown"
    private(set) var posted: [String] = []

    // UNUserNotificationCenter traps outside an app bundle, so a bare swift run must skip it.
    private var available: Bool { Bundle.main.bundleIdentifier != nil }

    func setup() {
        guard available else { return }
        let c = UNUserNotificationCenter.current()
        c.delegate = self
        c.requestAuthorization(options: [.alert, .sound]) { [weak self] _, _ in self?.refreshAuthorization() }
    }

    func refreshAuthorization() {
        guard available else { return }
        UNUserNotificationCenter.current().getNotificationSettings { s in
            let names: [UNAuthorizationStatus: String] = [.authorized: "authorized", .denied: "denied",
                                                          .notDetermined: "notDetermined", .provisional: "provisional"]
            let value = "\(names[s.authorizationStatus] ?? "other") alert=\(s.alertSetting == .enabled) sound=\(s.soundSetting == .enabled)"
            DispatchQueue.main.async { self.authorization = value }
        }
    }

    func post(sessionId: String, title: String, body: String, sound: Bool) {
        guard available else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.userInfo = ["sid": sessionId]
        if sound { content.sound = .default }
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: sessionId, content: content, trigger: nil)) { err in
            let line = "\(Date().timeIntervalSince1970) \(title) sound=\(sound) error=\(err.map { "\($0)" } ?? "none")"
            DispatchQueue.main.async { self.posted = Array((self.posted + [line]).suffix(20)) }
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
        done([.banner, .sound])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler done: @escaping () -> Void) {
        if let sid = response.notification.request.content.userInfo["sid"] as? String {
            DispatchQueue.main.async { self.onClick?(sid) }
        }
        done()
    }
}
