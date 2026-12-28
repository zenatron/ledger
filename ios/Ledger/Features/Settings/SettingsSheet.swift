import SwiftUI
import WidgetKit

/// Settings, laid out as the web's: you, what needs you, the workspace, its
/// tools, and the app. Everything the web's settings do, done here.
struct SettingsSheet: View {
    let me: Me
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @Environment(\.ledgerAccent) private var accent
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
                        link("Members", value: "\(me.members.count)", symbol: "person.2") { MembersScreen() }
                        link("Categories", value: "\(me.categories.count)", symbol: "square.on.circle") { CategoriesScreen() }
                        link("Harmony", symbol: nil) { HarmonySettingsScreen() }
                        link("Advanced", symbol: "gearshape") { AdvancedScreen() }
                        if isOwner {
                            link("Security log", symbol: "exclamationmark.shield") { SecurityLogScreen() }
                        }
                    }

                    section("Bank and assistants") {
                        link("Reconcile", "Tick a bank statement against this ledger", symbol: "doc.badge.ellipsis",
                             alpha: true) { ReconcileScreen(me: me) }
                        link("Bank sync", "Bring in card and bank transactions, read-only", symbol: "building.columns",
                             alpha: true) { BankSyncScreen() }
                        link("API & MCP", "Connect Claude or another assistant", symbol: "point.3.connected.trianglepath.dotted",
                             alpha: true) { TokensScreen(me: me) }
                    }

                    section("This phone") {
                        link("Notifications", symbol: "bell") { NotificationsScreen() }
                        link("Appearance", value: (AppTheme(rawValue: theme) ?? .system).label, symbol: "paintpalette") { AppearanceScreen(me: me) }
                        if Biometrics.available { faceIDRow }
                        link("Help", symbol: "questionmark.circle") { HelpScreen() }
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

    /// Whose books these are: everyone in them, the household's name, and you.
    private var household: some View {
        VStack(spacing: 6) {
            HStack(spacing: -10) {
                ForEach(me.members.prefix(5), id: \.id) { m in
                    Text(String(m.name.prefix(1)).uppercased())
                        .font(Typeface.display(20, relativeTo: .headline))
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge) // the circle doesn't grow
                        .foregroundStyle(Palette.paper)
                        .frame(width: 48, height: 48)
                        .background(Circle().fill(m.id == me.member.id ? accent : Palette.ink2))
                        .overlay(Circle().strokeBorder(Palette.paper, lineWidth: 3))
                }
            }
            .accessibilityHidden(true)
            Text(me.workspace.name)
                .font(Typeface.display(28, relativeTo: .title))
                .foregroundStyle(Palette.ink)
                .accessibilityAddTraits(.isHeader)
            Text("You're \(me.member.name), \(isOwner ? "an owner" : "a \(me.member.role)")")
                .font(Typeface.body(16))
                .foregroundStyle(Palette.ink3)
        }
        .multilineTextAlignment(.center)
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
                tile("faceid")
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(Biometrics.name) to show Safe to Spend").font(Typeface.body(17)).foregroundStyle(Palette.ink)
                    Text("Asks before the figure is revealed, hides it again when you leave the app, and masks it on the widget.")
                        .font(Typeface.body(13))
                        .foregroundStyle(Palette.ink3)
                }
            }
        }
        .tint(accent)
        .padding(.horizontal, 16)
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
            CardStack(inset: 60) { content() }
        }
    }

    private func tile(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 17))
            .foregroundStyle(Palette.ink2)
            .frame(width: 30, height: 30)
            .accessibilityHidden(true)
    }

    /// A row says what's behind it only when its name doesn't, and its current
    /// value when it has one. No symbol means it's Harmony's, who has a face.
    private func link<D: View>(_ title: String, _ subtitle: String? = nil, value: String? = nil, symbol: String?,
                               alpha: Bool = false, @ViewBuilder destination: () -> D) -> some View {
        NavigationLink { destination() } label: {
            HStack(spacing: 14) {
                if let symbol { tile(symbol) } else { HarmonyFace(size: 30) }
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
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .frame(minHeight: 50)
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
