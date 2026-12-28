import SwiftUI
import UserNotifications

/// Which events reach this phone, and the email-free summary digest. The
/// switches are the web's "Push" column: one setting for every device.
struct NotificationsScreen: View {
    @Environment(Session.self) private var session
    @Environment(\.ledgerAccent) private var accent
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @State private var prefs: NotificationPrefs?
    @State private var systemAllowed: Bool?
    @State private var errorText: String?
    @State private var rung = 0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if systemAllowed == false {
                    VStack(alignment: .leading, spacing: 10) {
                        Label("Notifications are off for Ledger in iOS Settings", systemImage: "bell.slash")
                            .font(Typeface.body(15, .semibold))
                            .foregroundStyle(Palette.pending)
                        Text("Nothing below reaches this phone until they're allowed.")
                            .font(Typeface.body(14))
                            .foregroundStyle(Palette.ink2)
                        Button("Open Settings") {
                            if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
                        }
                        .font(Typeface.body(15, .semibold))
                        .tint(accent)
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Palette.pending.opacity(0.12)))
                    .padding(.bottom, 20)
                }

                if let prefs {
                    DeskBell(rung: rung, muted: systemAllowed == false)
                    Text(systemAllowed == false ? "Silent until iOS allows them"
                         : "\(prefs.events.filter(\.push).count) of \(prefs.events.count) kinds reach this phone")
                        .font(Typeface.body(15, .medium))
                        .monospacedDigit()
                        .foregroundStyle(Palette.ink2)
                        .frame(maxWidth: .infinity)
                        .padding(.bottom, 24)

                    Overline(text: "Push to this phone").padding(.leading, 4).padding(.bottom, 10)
                    CardStack {
                        ForEach(prefs.events) { e in
                            Toggle(e.label, isOn: Binding(get: { e.push }, set: { on in Task { await set(e.id, on) } }))
                                .font(Typeface.body(17))
                                .foregroundStyle(Palette.ink)
                                .tint(accent)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 10)
                        }
                    }
                    Text("The same switches as Push on the web, so they apply to every phone and browser you use.")
                        .font(Typeface.body(13))
                        .foregroundStyle(Palette.ink3)
                        .padding(.top, 10)

                    Overline(text: "Summary").padding(.top, 28).padding(.bottom, 10)
                    Picker("Summary", selection: Binding(get: { prefs.summaryCadence }, set: { c in Task { await setCadence(c) } })) {
                        Text("Off").tag("off")
                        Text("Weekly").tag("weekly")
                        Text("Monthly").tag("monthly")
                    }
                    .pickerStyle(.segmented)
                    Text("A recap of where the money went, sent as a notification at the end of each week or month.")
                        .font(Typeface.body(13))
                        .foregroundStyle(Palette.ink3)
                        .padding(.top, 10)
                } else if let errorText {
                    Text(errorText).font(Typeface.body(16)).foregroundStyle(Palette.ink3)
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 60)
                }

                if let errorText, prefs != nil {
                    Text(errorText).font(Typeface.body(14)).foregroundStyle(Palette.deny).padding(.top, 12)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
        }
        .paperBackground()
        .navigationTitle("Notifications")
        .navigationBarTitleDisplayMode(.inline)
        // Asked separately: iOS can be slow to answer, and the switches don't depend on it.
        .task { await checkSystem() }
        .task { await load() }
        .onChange(of: scenePhase) { _, p in if p == .active { Task { await checkSystem() } } }
        .sensoryFeedback(.selection, trigger: prefs?.events.map(\.push))
    }

    private func checkSystem() async {
        let s = await UNUserNotificationCenter.current().notificationSettings()
        systemAllowed = s.authorizationStatus == .authorized || s.authorizationStatus == .provisional
            || s.authorizationStatus == .ephemeral
    }

    private func load() async {
        guard let api = session.api else { return }
        do {
            prefs = try await api.get("notifications")
            errorText = nil
        } catch {
            session.handle(error)
            errorText = error.localizedDescription
        }
    }

    private func set(_ id: String, _ on: Bool) async {
        guard let api = session.api, var p = prefs else { return }
        // Optimistic: the switch moves now, and moves back if the server says no.
        p.events = p.events.map { $0.id == id ? .init(id: $0.id, label: $0.label, push: on) : $0 }
        prefs = p
        if on { rung += 1 }
        do {
            let _: ActionOK = try await api.post("notifications", json: PushPref(eventType: id, push: on))
            errorText = nil
        } catch {
            session.handle(error)
            errorText = error.localizedDescription
            await load()
        }
    }

    private func setCadence(_ c: String) async {
        guard let api = session.api, var p = prefs else { return }
        p.summaryCadence = c
        prefs = p
        do {
            let _: ActionOK = try await api.post("notifications", json: ["summaryCadence": c])
            errorText = nil
        } catch {
            session.handle(error)
            errorText = error.localizedDescription
            await load()
        }
    }
}

/// The bell on the desk. Switching something on strikes it; muted by iOS, it
/// sits grey.
private struct DeskBell: View {
    let rung: Int
    let muted: Bool
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var down = false
    @State private var tilt = 0.0

    var body: some View {
        Image(down ? "set-bell-down" : "set-bell")
            .resizable()
            .scaledToFit()
            .frame(width: 170, height: 170)
            .saturation(muted ? 0 : 1)
            .opacity(muted ? 0.55 : 1)
            .rotationEffect(.degrees(tilt), anchor: .bottom)
            .frame(maxWidth: .infinity)
            .frame(height: 150)
            .accessibilityHidden(true)
            .task(id: rung) {
                guard rung > 0, !muted else { return }
                down = true
                Haptics.thud()
                if !still {
                    for angle in [-3.0, 2.0, -1.0, 0] {
                        withAnimation(.easeOut(duration: 0.07)) { tilt = angle }
                        try? await Task.sleep(for: .milliseconds(70))
                    }
                } else {
                    try? await Task.sleep(for: .milliseconds(250))
                }
                down = false
                tilt = 0
            }
    }
}

nonisolated struct NotificationPrefs: Codable, Sendable {
    struct Event: Codable, Sendable, Identifiable, Hashable {
        let id: String
        let label: String
        let push: Bool
    }
    var events: [Event]
    var summaryCadence: String
}

nonisolated struct PushPref: Encodable, Sendable {
    let eventType: String
    let push: Bool
}
