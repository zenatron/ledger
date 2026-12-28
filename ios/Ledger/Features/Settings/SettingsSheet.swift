import SwiftUI
import WidgetKit

/// Settings, laid out as the web's: you, what needs you, the workspace, its
/// tools, and the app. Everything the web's settings do, done here.
struct SettingsSheet: View {
    let me: Me
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @Environment(\.ledgerAccent) private var accent
    @Environment(\.colorScheme) private var scheme
    @AppStorage(AppTheme.key) private var theme = AppTheme.system.rawValue
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var confirmSignOut = false
    @State private var deleting = false
    @AppStorage(Biometrics.settingKey) private var requireAuth = false

    private var isOwner: Bool { me.member.role == "owner" }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    household
                    if Push.shared.awaiting > 0 { attention }

                    section("Workspace") {
                        link("Members", value: "\(me.members.count)", art: "members") { MembersScreen() }
                        link("Categories", value: "\(me.categories.count)", art: "categories") { CategoriesScreen() }
                        link("Harmony", art: nil) { HarmonySettingsScreen() }
                        link("Advanced", art: "advanced") { AdvancedScreen() }
                        if isOwner {
                            link("Security log", art: "security") { SecurityLogScreen() }
                        }
                    }

                    section("Bank and assistants") {
                        link("Reconcile", "Tick a bank statement against this ledger", art: "reconcile",
                             alpha: true) { ReconcileScreen(me: me) }
                        link("Bank sync", "Bring in card and bank transactions, read-only", art: "bank",
                             alpha: true) { BankSyncScreen() }
                        link("API & MCP", "Connect Claude or another assistant", art: "api",
                             alpha: true) { TokensScreen(me: me) }
                    }

                    section("This phone") {
                        link("Notifications", art: "bell") { NotificationsScreen() }
                        link("Appearance", value: (AppTheme(rawValue: theme) ?? .system).label, art: scheme == .dark ? "lamp-off" : "lamp-on") { AppearanceScreen(me: me) }
                        if Biometrics.available { faceIDRow }
                        link("Help", art: "helpbook") { HelpScreen() }
                    }

                    CardStack {
                        plainRow("Sign out", color: Palette.ink) { confirmSignOut = true }
                        if isOwner { plainRow("Delete this workspace…", color: Palette.deny) { deleting = true } }
                    }

                    Text("Ledger \(Bundle.main.versionString)\n\(session.lastServer.replacingOccurrences(of: "https://", with: ""))")
                        .font(Typeface.body(13))
                        .foregroundStyle(Palette.ink3)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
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
                Text("Your server cancels this phone's access, and what's stored here is removed.")
            }
        }
        .sheet(isPresented: $deleting) { DeleteWorkspaceSheet(me: me) }
        .presentationDetents([.large])
    }

    // MARK: pieces

    /// Whose books these are, on their own plate, and you.
    private var household: some View {
        VStack(spacing: 10) {
            Nameplate(name: me.workspace.name)
            Text("You're \(me.member.name), \(isOwner ? "an owner" : "a \(me.member.role)")")
                .font(Typeface.body(16))
                .foregroundStyle(Palette.ink3)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 8)
    }

    private func plainRow(_ title: String, color: Color, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(Typeface.body(17))
                .foregroundStyle(color)
                .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                .padding(.horizontal, 16)
                .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
    }

    private var attention: some View {
        Button { dismiss() } label: {
            HStack(spacing: 14) {
                Text("\(Push.shared.awaiting)")
                    .font(Typeface.body(17, .bold))
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(Palette.pending))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Needs your attention").font(Typeface.body(17, .semibold)).foregroundStyle(Palette.pending)
                    Text("\(Push.shared.awaiting) awaiting a decision").font(Typeface.body(14)).foregroundStyle(Palette.ink2)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(Palette.pending)
            }
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Palette.pending.opacity(0.12)))
        }
        .buttonStyle(.plain)
    }

    private var faceIDRow: some View {
        Toggle(isOn: Binding(get: { requireAuth }, set: { on in
            // Turning it off is a way to see the figure, so it asks too.
            if on { setRequireAuth(true) } else {
                Task { if await Biometrics.authenticate(reason: "Stop asking before showing Safe to Spend") { setRequireAuth(false) } }
            }
        })) {
            HStack(spacing: 14) {
                Miniature(name: "lock", size: 48)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(Biometrics.name) to show Safe to Spend").font(Typeface.body(17)).foregroundStyle(Palette.ink)
                    Text("Asks before the figure is revealed, hides it again when you leave the app, and masks it on the widget.")
                        .font(Typeface.body(13))
                        .foregroundStyle(Palette.ink3)
                }
            }
        }
        .tint(accent)
        .padding(.leading, 12)
        .padding(.trailing, 16)
        .padding(.vertical, 12)
    }

    private func setRequireAuth(_ on: Bool) {
        requireAuth = on
        WidgetBridge.hidden = on
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetBridge.kind)
    }

    private func section<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Overline(text: title).padding(.horizontal, 4)
            CardStack(inset: 74) { content() }
        }
    }

    /// A row says what's behind it only when its name doesn't, and its current
    /// value when it has one. No art means it's Harmony's, who has a face.
    private func link<D: View>(_ title: String, _ subtitle: String? = nil, value: String? = nil, art: String?,
                               alpha: Bool = false, @ViewBuilder destination: () -> D) -> some View {
        NavigationLink { destination() } label: {
            HStack(spacing: 14) {
                if let art { Miniature(name: art, size: 48) } else { HarmonyFace(size: 38).frame(width: 48) }
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(title).font(Typeface.body(17)).foregroundStyle(Palette.ink)
                        if alpha { StateChip(text: "Alpha") }
                    }
                    if let value, textSize.isAccessibilitySize {
                        Text(value).font(Typeface.body(14)).foregroundStyle(Palette.ink3)
                    }
                    if let subtitle {
                        Text(subtitle).font(Typeface.body(14)).foregroundStyle(Palette.ink3).multilineTextAlignment(.leading)
                    }
                }
                Spacer(minLength: 8)
                if let value, !textSize.isAccessibilitySize { Text(value).font(Typeface.body(16)).monospacedDigit().foregroundStyle(Palette.ink3) }
                Chevron()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .frame(minHeight: 60)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
    }
}

extension Bundle {
    var versionString: String {
        let v = infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let b = infoDictionary?["CFBundleVersion"] as? String ?? "?"
        return "\(v) (\(b))"
    }
}
