import DeviceActivity
import FamilyControls
import SwiftUI
import UserNotifications

private let monitorName = DeviceActivityName("instagram-one-minute")
private let eventName = DeviceActivityEvent.Name("selected-app-one-minute")
private let diagnosticGroup = "group.ch.veat.nettle"

struct ContentView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var selection = FamilyActivitySelection()
    @State private var showingPicker = false
    @State private var status = "Choose Instagram, then start the one-minute monitor."
    @State private var isMonitoring = false
    @State private var authorizationStatus = "Checking…"
    @State private var notificationStatus = "Checking…"
    @State private var registeredStatus = "Checking…"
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
                        Text("App time monitor")
                            .font(.largeTitle.bold())
                        Text("A tiny Screen Time API demo")
                            .foregroundStyle(.secondary)
                    }

                    VStack(alignment: .leading, spacing: 12) {
                        Label("Selected apps", systemImage: "app.badge")
                            .font(.headline)
                        Text(selection.applicationTokens.isEmpty ? "No app selected" : "\(selection.applicationTokens.count) app selected")
                            .foregroundStyle(.secondary)
                        Button("Choose Instagram") {
                            Task { await authorizeAndChooseApp() }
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
                    .disabled(selection.applicationTokens.isEmpty)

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
            diagnosticRow("Last start attempt", lastStartAttempt)
            diagnosticRow("Threshold callback", lastCallback)
            diagnosticRow("Notification request", lastNotificationRequest)

            Text("Leave this screen, use the selected app for a full minute, then return here. Status refreshes every two seconds while Nettle is open.")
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
    private func authorizeAndChooseApp() async {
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
        let defaults = UserDefaults(suiteName: diagnosticGroup)
        defaults?.set(Date().timeIntervalSince1970, forKey: "monitorStartAttempt")
        defaults?.set("Start requested; checking notification permission", forKey: "monitorStartResult")
        defaults?.synchronize()
        await refreshDiagnostics()

        do {
            let notificationCenter = UNUserNotificationCenter.current()
            let currentSettings = await notificationCenter.notificationSettings()
            if currentSettings.authorizationStatus == .notDetermined {
                let granted = try await notificationCenter.requestAuthorization(options: [.alert, .sound])
                guard granted else {
                    status = "Allow notifications in Settings to see the threshold event."
                    defaults?.set("Start stopped: notification permission was denied", forKey: "monitorStartResult")
                    defaults?.synchronize()
                    await refreshDiagnostics()
                    return
                }
            } else if currentSettings.authorizationStatus == .denied {
                status = "Allow notifications in Settings to see the threshold event."
                defaults?.set("Start stopped: notification permission is denied", forKey: "monitorStartResult")
                defaults?.synchronize()
                await refreshDiagnostics()
                return
            }

            let schedule = DeviceActivitySchedule(
                intervalStart: DateComponents(hour: 0, minute: 0),
                intervalEnd: DateComponents(hour: 23, minute: 59),
                repeats: true
            )
            let event = DeviceActivityEvent(
                applications: selection.applicationTokens,
                threshold: DateComponents(minute: 1)
            )
            DeviceActivityCenter().stopMonitoring([monitorName])
            try DeviceActivityCenter().startMonitoring(monitorName, during: schedule, events: [eventName: event])
            isMonitoring = true
            status = "Monitor restarted. Use the selected app for one minute, then return to check Debug status."
            defaults?.set("startMonitoring succeeded", forKey: "monitorStartResult")
            defaults?.synchronize()
            await refreshDiagnostics()
        } catch {
            status = "Could not start monitoring: \(error.localizedDescription)"
            defaults?.set("startMonitoring failed: \(error.localizedDescription)", forKey: "monitorStartResult")
            defaults?.synchronize()
            await refreshDiagnostics()
        }
    }

    @MainActor
    private func refreshDiagnostics() async {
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
