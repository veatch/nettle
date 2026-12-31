import DeviceActivity
import ManagedSettings
import UserNotifications

private let diagnosticGroup = "group.ch.veat.nettle"
private let monitorName = DeviceActivityName("instagram-one-minute")
private let shieldAppliedAtKey = "shieldAppliedAt"

final class DeviceActivityMonitorExtension: DeviceActivityMonitor {
    private let store = ManagedSettingsStore(named: .init("daily-app-limit"))

    override func intervalDidStart(for activity: DeviceActivityName) {
        super.intervalDidStart(for: activity)
        guard activity == monitorName else { return }

        let defaults = UserDefaults(suiteName: diagnosticGroup)
        if let appliedAt = defaults?.object(forKey: shieldAppliedAtKey) as? Date,
           Calendar.current.isDateInToday(appliedAt) {
            // Re-registering an active schedule can also trigger intervalDidStart.
            return
        }

        store.shield.applications = nil
    }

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

        guard activity == monitorName,
              let applications = DeviceActivityCenter().events(for: activity)[event]?.applications,
              !applications.isEmpty else {
            defaults?.set("Callback has no matching registered apps to shield", forKey: "notificationRequestResult")
            defaults?.set(Date().timeIntervalSince1970, forKey: "notificationRequestTime")
            defaults?.synchronize()
            return
        }

        let now = Date()
        let appliedAt = defaults?.object(forKey: shieldAppliedAtKey) as? Date
        let alreadyShielded = appliedAt.map { Calendar.current.isDate($0, inSameDayAs: now) } == true
            ? store.shield.applications ?? []
            : []
        defaults?.set(now, forKey: shieldAppliedAtKey)
        defaults?.synchronize()
        store.shield.applications = alreadyShielded.union(applications)

        let content = UNMutableNotificationContent()
        content.title = "One-minute limit reached"
        content.body = "iOS has blocked your selected apps until the next daily window."
        content.sound = .default

        let request = UNNotificationRequest(
            identifier: "selected-app-one-minute-\(Calendar.current.startOfDay(for: now).timeIntervalSince1970)",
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
