import DeviceActivity
import UserNotifications

private let diagnosticGroup = "group.ch.veat.nettle"

final class DeviceActivityMonitorExtension: DeviceActivityMonitor {
    override func eventDidReachThreshold(
        _ event: DeviceActivityEvent.Name,
        activity: DeviceActivityName
    ) {
        super.eventDidReachThreshold(event, activity: activity)

        let defaults = UserDefaults(suiteName: diagnosticGroup)
        defaults?.set(Date().timeIntervalSince1970, forKey: "thresholdCallbackTime")
        defaults?.set(activity.rawValue, forKey: "thresholdActivity")
        defaults?.set(event.rawValue, forKey: "thresholdEvent")
        defaults?.synchronize()

        guard event == DeviceActivityEvent.Name("selected-app-one-minute") else {
            defaults?.set("Callback received for unexpected event", forKey: "notificationRequestResult")
            defaults?.set(Date().timeIntervalSince1970, forKey: "notificationRequestTime")
            defaults?.synchronize()
            return
        }

        let content = UNMutableNotificationContent()
        content.title = "One-minute test reached"
        content.body = "Your selected app has been used for one minute today. Screen Time monitoring is working."
        content.sound = .default

        let request = UNNotificationRequest(
            identifier: "selected-app-one-minute-\(Calendar.current.startOfDay(for: Date()).timeIntervalSince1970)",
            content: content,
            trigger: nil
        )
        defaults?.set(Date().timeIntervalSince1970, forKey: "notificationRequestTime")
        defaults?.set("Submitting local notification", forKey: "notificationRequestResult")
        defaults?.synchronize()

        UNUserNotificationCenter.current().add(request) { error in
            defaults?.set(
                error.map { "Notification request failed: \($0.localizedDescription)" } ?? "Notification request accepted",
                forKey: "notificationRequestResult"
            )
            defaults?.synchronize()
        }
    }
}
