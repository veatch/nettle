import DeviceActivity
import ManagedSettings
import UserNotifications

private let diagnosticGroup = "group.ch.veat.nettle"
private let monitorName = DeviceActivityName("instagram-one-minute")
private let shieldAppliedAtKey = "shieldAppliedAt"
private let shieldLock = NSLock()

final class DeviceActivityMonitorExtension: DeviceActivityMonitor {
    private let store = ManagedSettingsStore(named: .init("daily-app-limit"))

    override func intervalDidStart(for activity: DeviceActivityName) {
        super.intervalDidStart(for: activity)
        guard activity == monitorName else { return }

        shieldLock.withLock {
            let defaults = UserDefaults(suiteName: diagnosticGroup)
            // Re-registering an active schedule can also trigger intervalDidStart.
            guard hasShieldsToday(at: Date(), defaults: defaults) else {
                store.clearAllSettings()
                return
            }
            if let domains = store.shield.webDomains, !domains.isEmpty {
                applyWebsiteFilter(for: domains)
            }
        }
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

        let isWebsite = event.rawValue.hasPrefix("selected-website-one-minute-")
        guard activity == monitorName,
              let limit = DeviceActivityCenter().events(for: activity)[event],
              isWebsite ? !limit.webDomains.isEmpty : !limit.applications.isEmpty else {
            defaults?.set("Callback has no matching apps or websites to shield", forKey: "notificationRequestResult")
            defaults?.set(Date().timeIntervalSince1970, forKey: "notificationRequestTime")
            defaults?.synchronize()
            return
        }

        let now = shieldLock.withLock {
            let now = Date()
            if !hasShieldsToday(at: now, defaults: defaults) {
                store.clearAllSettings()
            }
            if isWebsite {
                // A web domain event can implicitly include an associated app.
                let domains = (store.shield.webDomains ?? []).union(limit.webDomains)
                store.shield.webDomains = domains
                applyWebsiteFilter(for: domains)
            } else {
                store.shield.applications = (store.shield.applications ?? []).union(limit.applications)
            }
            defaults?.set(now, forKey: shieldAppliedAtKey)
            defaults?.synchronize()
            return now
        }

        let content = UNMutableNotificationContent()
        content.title = isWebsite ? "Website limit reached" : "One-minute limit reached"
        content.body = isWebsite
            ? "Your selected website reached one minute of use and is blocked until the next daily window."
            : "iOS has blocked your selected apps until the next daily window."
        content.sound = .default

        let request = UNNotificationRequest(
            identifier: "\(event.rawValue)-\(Calendar.current.startOfDay(for: now).timeIntervalSince1970)",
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

    private func applyWebsiteFilter(for domains: Set<WebDomainToken>) {
        store.webContent.blockedByFilter = .specific(Set(domains.map(WebDomain.init(token:))))
    }

    private func hasShieldsToday(at date: Date, defaults: UserDefaults?) -> Bool {
        guard let appliedAt = defaults?.object(forKey: shieldAppliedAtKey) as? Date else { return false }
        return Calendar.current.isDate(appliedAt, inSameDayAs: date)
    }
}
