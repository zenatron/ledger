import SwiftUI
import WidgetKit

/// Settings, laid out as the web's: you, what needs you, the workspace, its
/// tools, and the app. Screens a phone does well are native; the rest
/// (connecting a bank, API tokens, the model) open the same page on your
/// server, in Safari, and say so.
struct SettingsSheet: View {
    let me: Me
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @Environment(\.ledgerAccent) private var accent
    @Environment(\.openURL) private var openURL
    @State private var confirmSignOut = false
    @AppStorage(Biometrics.settingKey) private var requireAuth = false

    private var isOwner: Bool { me.member.role == "owner" }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    profile
                    if Push.shared.awaiting > 0 { attention }

                    section("Workspace") {
                        link("Members", "\(me.members.count) \(me.members.count == 1 ? "person" : "people") · approvals and invites",
                             symbol: "person.2") { MembersScreen() }
                        link("Categories", "Add custom spending categories", symbol: "square.on.circle") { CategoriesScreen() }
                        link("Notifications", "What reaches this phone, and the summary", symbol: "bell") { NotificationsScreen() }
                        web("Harmony", "Safe to Spend, bill reading, and optional AI assistance",
                            symbol: "sparkles", path: "settings/intelligence", badge: "Alpha")
                        web("Advanced", "Timing, thresholds, nudges, and limits", symbol: "gearshape", path: "settings/advanced")
                        if isOwner {
                            link("Security log", "Sign-ins, role changes, and who did what from where",
                                 symbol: "exclamationmark.shield") { SecurityLogScreen() }
                        }
                    }

                    section("Tools") {
                        web("Reconcile", "Tick a bank statement against this ledger", symbol: "doc.badge.ellipsis",
                            path: "reconcile", badge: "Alpha")
                        web("Bank sync", "Pull card and bank transactions in, read-only", symbol: "building.columns",
                            path: "settings/bank", badge: "Alpha")
                        web("API & MCP", "Connect Claude or another assistant", symbol: "point.3.connected.trianglepath.dotted",
                            path: "settings/api", badge: "Alpha")
                    }

                    section("App") {
                        link("Appearance", "Theme and the workspace accent", symbol: "paintpalette") { AppearanceScreen(me: me) }
                        if Biometrics.available { faceIDRow }
                        web("Help", "Approvals, gift mode, buckets, budgets", symbol: "questionmark.circle", path: "settings/help")
                    }

                    section("This device") {
                        info("Server", session.lastServer.replacingOccurrences(of: "https://", with: ""))
                        info("Version", Bundle.main.versionString)
                    }

                    if isOwner {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Danger zone").font(Typeface.body(16, .semibold)).foregroundStyle(Palette.deny)
                            Text("Deleting \(me.workspace.name) removes every purchase, bucket, budget and member for good. It's done on the web, where you'll be asked to confirm.")
                                .font(Typeface.body(14))
                                .foregroundStyle(Palette.ink2)
                            Button("Delete this workspace on the web…") { open("") }
                                .font(Typeface.body(15, .semibold))
                                .foregroundStyle(Palette.deny)
                        }
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Palette.surface))
                        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Palette.deny.opacity(0.35)))
                    }

                    Text("Ledger for iOS \(Bundle.main.versionString)")
                        .font(Typeface.body(13))
                        .foregroundStyle(Palette.ink4)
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
                Text("This device's token is revoked on your server.")
            }
        }
        .presentationDetents([.large])
    }

    // MARK: pieces

    private var profile: some View {
        HStack(spacing: 14) {
            Circle()
                .fill(accent)
                .overlay(Text(String(me.member.name.prefix(1)).uppercased()).font(Typeface.display(24)).foregroundStyle(.white))
                .frame(width: 56, height: 56)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(me.member.name).font(Typeface.body(19, .semibold)).foregroundStyle(Palette.ink)
                Text("\(me.member.role.capitalized) · \(me.workspace.name)")
                    .font(Typeface.body(15))
                    .foregroundStyle(Palette.ink3)
            }
            Spacer()
            Button { confirmSignOut = true } label: {
                Text("Sign out")
                    .font(Typeface.body(15, .semibold))
                    .foregroundStyle(Palette.ink)
                    .fixedSize()
                    .padding(.horizontal, 16)
                    .frame(minHeight: 40)
                    .overlay(Capsule().strokeBorder(Palette.hairlineStrong))
            }
            .buttonStyle(.plain)
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Palette.surface)
            .shadow(color: Palette.ink.opacity(0.05), radius: 10, y: 4))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Palette.hairline))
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
            CardStack { content() }
        }
    }

    private func tile(_ symbol: String) -> some View {
        Circle()
            .fill(accent.opacity(0.16))
            .overlay(Image(systemName: symbol).font(.system(size: 17)).foregroundStyle(accent))
            .frame(width: 42, height: 42)
            .accessibilityHidden(true)
    }

    private func rowLabel(_ title: String, _ subtitle: String, symbol: String, badge: String? = nil, trailing: String) -> some View {
        HStack(spacing: 14) {
            tile(symbol)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(title).font(Typeface.body(17)).foregroundStyle(Palette.ink)
                    if let badge { StateChip(text: badge.uppercased(), color: accent, filled: true) }
                }
                Text(subtitle).font(Typeface.body(14)).foregroundStyle(Palette.ink3).multilineTextAlignment(.leading)
            }
            Spacer(minLength: 8)
            Image(systemName: trailing).font(.system(size: 14, weight: .semibold)).foregroundStyle(Palette.ink4)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
    }

    private func link<D: View>(_ title: String, _ subtitle: String, symbol: String, @ViewBuilder destination: () -> D) -> some View {
        NavigationLink { destination() } label: {
            rowLabel(title, subtitle, symbol: symbol, trailing: "chevron.right")
        }
        .buttonStyle(RowPressStyle())
    }

    private func web(_ title: String, _ subtitle: String, symbol: String, path: String, badge: String? = nil) -> some View {
        Button { open(path) } label: {
            rowLabel(title, subtitle, symbol: symbol, badge: badge, trailing: "arrow.up.right")
        }
        .buttonStyle(RowPressStyle())
        .accessibilityHint("Opens on the web")
    }

    private func info(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).foregroundStyle(Palette.ink3)
            Spacer()
            Text(value).foregroundStyle(Palette.ink).lineLimit(1)
        }
        .font(Typeface.body(17))
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
    }

    /// The same page on the household's server, in Safari.
    private func open(_ path: String) {
        guard let base = URL(string: session.lastServer) else { return }
        openURL(base.appending(path: "w/\(me.workspace.slug)/\(path)"))
    }
}

extension Bundle {
    var versionString: String {
        let v = infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let b = infoDictionary?["CFBundleVersion"] as? String ?? "?"
        return "\(v) (\(b))"
    }
}
