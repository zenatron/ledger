import SwiftUI
import WidgetKit

struct SettingsSheet: View {
    let me: Me
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @Environment(\.ledgerAccent) private var accent
    @State private var confirmSignOut = false
    @AppStorage(Biometrics.settingKey) private var requireAuth = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 14) {
                        WorkspaceMark(name: me.workspace.name, accent: accent, size: 52)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(me.workspace.name)
                                .font(Typeface.display(24))
                                .foregroundStyle(Palette.ink)
                            Text("Signed in as \(me.member.name)")
                                .font(Typeface.body(15))
                                .foregroundStyle(Palette.ink3)
                        }
                    }
                    .padding(.top, 8)

                    Overline(text: "This device").padding(.top, 32).padding(.bottom, 4)
                    Rule()
                    NavigationLink { NotificationsScreen() } label: {
                        HStack {
                            Text("Notifications").foregroundStyle(Palette.ink)
                            Spacer()
                            Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold)).foregroundStyle(Palette.ink4)
                        }
                        .font(Typeface.body(17))
                        .padding(.vertical, 14)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Rule()
                    row("Server", session.lastServer.replacingOccurrences(of: "https://", with: ""))
                    row("Currency", me.workspace.currency)
                    row("Version", Bundle.main.versionString)
                    if Biometrics.available {
                        Toggle(isOn: Binding(get: { requireAuth }, set: { on in
                            // Turning it off is a way to see the figure, so it asks too.
                            if on { setRequireAuth(true) } else {
                                Task { if await Biometrics.authenticate(reason: "Stop asking before showing Safe to Spend") { setRequireAuth(false) } }
                            }
                        })) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(Biometrics.name) to show Safe to Spend").foregroundStyle(Palette.ink)
                                Text("Asks before the figure is revealed, hides it again when you leave the app, and masks it on the widget.")
                                    .font(Typeface.body(13))
                                    .foregroundStyle(Palette.ink3)
                            }
                        }
                        .font(Typeface.body(17))
                        .tint(accent)
                        .padding(.vertical, 10)
                        Rule()
                    }

                    Text("Members, categories, approval rules and bank sync are still managed on the web for now.")
                        .font(Typeface.body(14))
                        .foregroundStyle(Palette.ink4)
                        .padding(.top, 14)

                    Button("Sign out", role: .destructive) { confirmSignOut = true }
                        .buttonStyle(OutlineButtonStyle(tint: Palette.deny))
                        .frame(maxWidth: .infinity)
                        .padding(.top, 32)
                }
                .padding(.horizontal, 20)
            }
            .paperBackground()
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .confirmationDialog("Sign out of Ledger on this device?", isPresented: $confirmSignOut, titleVisibility: .visible) {
                Button("Sign out", role: .destructive) {
                    Task {
                        dismiss()
                        await session.signOut()
                    }
                }
            } message: {
                Text("This device's token is revoked on your server.")
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func setRequireAuth(_ on: Bool) {
        requireAuth = on
        WidgetBridge.hidden = on
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetBridge.kind)
    }

    private func row(_ label: String, _ value: String) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text(label).foregroundStyle(Palette.ink3)
                Spacer()
                Text(value).foregroundStyle(Palette.ink).lineLimit(1)
            }
            .font(Typeface.body(17))
            .padding(.vertical, 14)
            Rule()
        }
    }
}

extension Bundle {
    var versionString: String {
        let v = infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let b = infoDictionary?["CFBundleVersion"] as? String ?? "?"
        return "\(v) (\(b))"
    }
}
