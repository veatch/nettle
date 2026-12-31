import DeviceActivity
import FamilyControls
import ManagedSettings
import SwiftUI
import UserNotifications

private let monitorName = DeviceActivityName("instagram-one-minute")
private let diagnosticGroup = "group.ch.veat.nettle"
private let limitStoreName = ManagedSettingsStore.Name("daily-app-limit")

struct ContentView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var selection = FamilyActivitySelection()
    @State private var showingPicker = false
    @State private var status = "Choose an app or website, then start the one-minute test."
    @State private var isMonitoring = false
    @State private var hasActiveRestrictions = false
    @State private var authorizationStatus = "Checking…"
    @State private var notificationStatus = "Checking…"
    @State private var registeredStatus = "Checking…"
    @State private var appShieldStatus = "Checking…"
    @State private var websiteShieldStatus = "Checking…"
    @State private var webContentFilterStatus = "Checking…"
    @State private var lastCallback = "No callback recorded"
    @State private var lastNotificationRequest = "No notification request recorded"
    @State private var lastStartAttempt = "No start attempt recorded"

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    Image(systemName: "hourglass")
                        .font(.system(size: 48, weight: .medium))
                        .foregroundStyle(.tint)

                    VStack(spacing: 6) {
                        Text("App and website limits")
                            .font(.largeTitle.bold())
                        Text("A tiny Screen Time API demo")
                            .foregroundStyle(.secondary)
                    }

                    VStack(alignment: .leading, spacing: 12) {
                        Label("Selection", systemImage: "app.badge")
                            .font(.headline)
                        Text("Apps \(selection.applicationTokens.count) · Websites \(selection.webDomainTokens.count)")
                            .foregroundStyle(.secondary)
                        Button("Choose apps and websites") {
                            Task { await authorizeAndShowPicker() }
                        }
                        .buttonStyle(.bordered)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(18)
                    .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 18))

                    Button {
                        Task { await startMonitoring() }
                    } label: {
                        Label(isMonitoring ? "Restart 1-minute test" : "Start 1-minute test", systemImage: "play.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(selection.applicationTokens.isEmpty && selection.webDomainTokens.isEmpty)

                    Button(action: unlock) {
                        Label("Unlock", systemImage: "lock.open")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .disabled(!hasActiveRestrictions)

                    Text(status)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)

                    diagnosticsPanel
                }
                .padding(24)
            }
            .navigationTitle("Nettle")
            .navigationBarTitleDisplayMode(.inline)
            .familyActivityPicker(isPresented: $showingPicker, selection: $selection)
            .task {
                await refreshDiagnostics()
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(2))
                    await refreshDiagnostics()
                }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    Task { await refreshDiagnostics() }
                }
            }
        }
    }

    private var diagnosticsPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Debug status", systemImage: "stethoscope")
                .font(.headline)

            diagnosticRow("Screen Time access", authorizationStatus)
            diagnosticRow("Notifications", notificationStatus)
            diagnosticRow("Monitor registered", registeredStatus)
            diagnosticRow("App shield", appShieldStatus)
            diagnosticRow("Website shield", websiteShieldStatus)
            diagnosticRow("Web content filter", webContentFilterStatus)
            diagnosticRow("Last start attempt", lastStartAttempt)
            diagnosticRow("Threshold callback", lastCallback)
            diagnosticRow("Notification request", lastNotificationRequest)

            Text("Use the selected app or open the selected site in Safari. Status refreshes every two seconds while Nettle is open.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.top, 2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 18))
    }

    private func diagnosticRow(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.footnote.monospaced())
                .textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @MainActor
    private func authorizeAndShowPicker() async {
        do {
            try await AuthorizationCenter.shared.requestAuthorization(for: .individual)
            await refreshDiagnostics()
            showingPicker = true
        } catch {
            status = "Screen Time permission was not granted: \(error.localizedDescription)"
            await refreshDiagnostics()
        }
    }

    @MainActor
    private func startMonitoring() async {
        let applications = selection.applicationTokens
        let webDomains = selection.webDomainTokens
        guard !applications.isEmpty || !webDomains.isEmpty else { return }

        let defaults = UserDefaults(suiteName: diagnosticGroup)
        defaults?.set(Date().timeIntervalSince1970, forKey: "monitorStartAttempt")
        defaults?.set("Registering the one-minute limit", forKey: "monitorStartResult")
        defaults?.synchronize()

        do {
            let schedule = DeviceActivitySchedule(
                intervalStart: DateComponents(hour: 0, minute: 0),
                intervalEnd: DateComponents(hour: 23, minute: 59),
                repeats: true
            )
            let threshold = DateComponents(minute: 1)
            var events: [DeviceActivityEvent.Name: DeviceActivityEvent] = [:]
            if !applications.isEmpty {
                let name = DeviceActivityEvent.Name("selected-app-one-minute-\(UUID().uuidString)")
                events[name] = DeviceActivityEvent(applications: applications, threshold: threshold)
            }
            for domain in webDomains {
                let name = DeviceActivityEvent.Name("selected-website-one-minute-\(UUID().uuidString)")
                events[name] = DeviceActivityEvent(webDomains: [domain], threshold: threshold)
            }
            try DeviceActivityCenter().startMonitoring(monitorName, during: schedule, events: events)
            isMonitoring = true
            status = "The one-minute test is active. Anything that reaches its limit is blocked until the next daily window."
            defaults?.set("startMonitoring succeeded", forKey: "monitorStartResult")
            defaults?.synchronize()

            let notificationCenter = UNUserNotificationCenter.current()
            let settings = await notificationCenter.notificationSettings()
            if settings.authorizationStatus == .notDetermined {
                _ = try? await notificationCenter.requestAuthorization(options: [.alert, .sound])
            }
        } catch {
            status = "Could not start monitoring: \(error.localizedDescription)"
            defaults?.set("startMonitoring failed: \(error.localizedDescription)", forKey: "monitorStartResult")
            defaults?.synchronize()
        }
        await refreshDiagnostics()
    }

    @MainActor
    private func unlock() {
        ManagedSettingsStore(named: limitStoreName).clearAllSettings()
        refreshRestrictionStatus()
        status = "Nettle’s blocks are cleared. Restart the one-minute test to run it again today."
    }

    @MainActor
    private func refreshRestrictionStatus() {
        let limitStore = ManagedSettingsStore(named: limitStoreName)
        let shieldedApps = limitStore.shield.applications?.count ?? 0
        let shieldedWebsites = limitStore.shield.webDomains?.count ?? 0
        let filteredWebsites: Int
        if case let .specific(domains)? = limitStore.webContent.blockedByFilter {
            filteredWebsites = domains.count
        } else {
            filteredWebsites = 0
        }

        appShieldStatus = shieldedApps == 0 ? "Inactive" : "Active (\(shieldedApps) selected)"
        websiteShieldStatus = shieldedWebsites == 0 ? "Inactive" : "Active (\(shieldedWebsites) selected)"
        webContentFilterStatus = filteredWebsites == 0 ? "Inactive" : "Active (\(filteredWebsites) selected)"
        hasActiveRestrictions = shieldedApps > 0 || shieldedWebsites > 0 || filteredWebsites > 0
    }

    @MainActor
    private func refreshDiagnostics() async {
        refreshRestrictionStatus()
        authorizationStatus = String(describing: AuthorizationCenter.shared.authorizationStatus)

        let notificationSettings = await UNUserNotificationCenter.current().notificationSettings()
        notificationStatus = "\(notificationSettings.authorizationStatus); alerts \(notificationSettings.alertSetting); sound \(notificationSettings.soundSetting)"

        let activities = DeviceActivityCenter().activities
        let registered = activities.contains { $0.rawValue == monitorName.rawValue }
        registeredStatus = registered ? "Yes (\(activities.count) total)" : "No (\(activities.count) total)"
        isMonitoring = registered

        guard let defaults = UserDefaults(suiteName: diagnosticGroup) else {
            lastCallback = "App Group unavailable; shared diagnostics cannot be read"
            return
        }
        defaults.synchronize()

        if let time = defaults.object(forKey: "monitorStartAttempt") as? TimeInterval {
            let result = defaults.string(forKey: "monitorStartResult") ?? "No result stored"
            lastStartAttempt = "\(Date(timeIntervalSince1970: time).formatted(date: .abbreviated, time: .standard)) — \(result)"
        }

        if let time = defaults.object(forKey: "thresholdCallbackTime") as? TimeInterval {
            let activity = defaults.string(forKey: "thresholdActivity") ?? "unknown activity"
            let event = defaults.string(forKey: "thresholdEvent") ?? "unknown event"
            lastCallback = "\(Date(timeIntervalSince1970: time).formatted(date: .abbreviated, time: .standard)) — \(activity) / \(event)"
        }

        if let requestTime = defaults.object(forKey: "notificationRequestTime") as? TimeInterval {
            let result = defaults.string(forKey: "notificationRequestResult") ?? "No result stored"
            lastNotificationRequest = "\(Date(timeIntervalSince1970: requestTime).formatted(date: .abbreviated, time: .standard)) — \(result)"
        }
    }
}
