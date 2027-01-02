import FerroDiskSentinel
import Foundation
import UserNotifications

/// Posts one notification as FerroDisk, then returns so the process can exit.
enum SystemNotification {
    static func deliver(_ alert: SentinelAlert) {
        // macOS only accepts notifications from a bundled app.
        guard Bundle.main.bundleIdentifier != nil else { return }
        let finished = DispatchSemaphore(value: 0)
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { allowed, error in
            guard allowed else {
                fputs("FerroDisk: notifications are off. \(error?.localizedDescription ?? "")\n", stderr)
                finished.signal()
                return
            }
            let content = UNMutableNotificationContent()
            content.title = alert.title
            content.body = alert.body
            UNUserNotificationCenter.current().add(
                UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
            ) { error in
                if let error { fputs("FerroDisk: \(error.localizedDescription)\n", stderr) }
                finished.signal()
            }
        }
        // The first time, macOS waits for the user to answer.
        _ = finished.wait(timeout: .now() + 120)
    }
}
