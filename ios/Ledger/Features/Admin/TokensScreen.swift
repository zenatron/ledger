import SwiftUI

/// Settings → API & MCP: personal access tokens for Claude or another
/// assistant, acting as you. A new token's secret is shown once.
struct TokensScreen: View {
    let me: Me
    @Environment(Session.self) private var session
    @Environment(\.ledgerAccent) private var accent
    @State private var page: TokensPage?
    @State private var loadError: Error?
    @State private var errorText: String?
    @State private var creating = false
    @State private var revoking: TokensPage.Token?
    @State private var secret: CreatedToken?
    @State private var revoked: String?
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        ScrollView {
            LoadGate(value: page, error: loadError) { p in content(p) }
                .padding(20)
        }
        .paperBackground()
        .navigationTitle("API & MCP")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { creating = true } label: { Image(systemName: "plus") }
                    .accessibilityLabel("New token")
                    .disabled(page == nil)
            }
        }
        .task { await load() }
        .sheet(isPresented: $creating) {
            NewTokenSheet { made in
                secret = made
                Task { await load() }
            }
        }
        .sheet(item: $secret) { made in SecretSheet(token: made, server: session.lastServer) }
        .confirmationDialog("Revoke \(revoking?.name ?? "this token")?",
                            isPresented: Binding(get: { revoking != nil }, set: { if !$0 { revoking = nil } }),
                            titleVisibility: .visible, presenting: revoking) { t in
            Button("Revoke", role: .destructive) { Task { await revoke(t) } }
        } message: { t in
            Text(isThisPhone(t) ? "This phone uses it, so you'll be signed out." : "Anything using it stops working at once.")
        }
    }

    @ViewBuilder
    private func content(_ p: TokensPage) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Each key lets Claude or another assistant act as you, only as far as it says.")
                .font(Typeface.body(14))
                .foregroundStyle(Palette.ink2)
            if p.tokens.isEmpty {
                Text("No tokens yet.").font(Typeface.body(15)).foregroundStyle(Palette.ink3)
            } else {
                board(p.tokens)
            }
            if let errorText { Text(errorText).font(Typeface.body(14)).foregroundStyle(Palette.deny) }
            VStack(alignment: .leading, spacing: 6) {
                Overline(text: "Connecting Claude")
                Text("Add an MCP server with the address \(session.lastServer)/mcp and the token as a Bearer header. Claude then sees the tools the token's permissions allow.")
                    .font(Typeface.body(13))
                    .foregroundStyle(Palette.ink3)
                    .textSelection(.enabled)
            }
            .padding(.top, 8)
        }
    }

    /// Every key that's out, on its hook.
    private func board(_ tokens: [TokensPage.Token]) -> some View {
        VStack(spacing: 8) {
            ForEach(tokens) { t in hook(t) }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 12)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .fill(LinearGradient(colors: [Color(red: 0.47, green: 0.29, blue: 0.16), Color(red: 0.27, green: 0.15, blue: 0.08)],
                                 startPoint: .topLeading, endPoint: .bottomTrailing))
            .shadow(color: .black.opacity(0.2), radius: 8, y: 5))
    }

    /// The token this phone signs its own requests with: matched, not guessed.
    private func isThisPhone(_ t: TokensPage.Token) -> Bool {
        !t.prefix.isEmpty && session.api?.token.hasPrefix(t.prefix) == true
    }

    private func hook(_ t: TokensPage.Token) -> some View {
        let gone = revoked == t.id
        // A month without opening anything, and the brass has gone dull.
        let stale = (t.lastUsedAt ?? t.createdAt) < Date.now.addingTimeInterval(-30 * 86400)
        let used = t.lastUsedAt.map { "Used \($0.formatted(.relative(presentation: .named)))" } ?? "Never used"
        let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
            : AnyLayout(HStackLayout(spacing: 4))
        return HStack(alignment: .top, spacing: 6) {
            ZStack(alignment: .top) {
                Miniature(name: "key", size: 54)
                    .rotationEffect(.degrees(90))
                    .frame(width: 30, height: 54)
                    .saturation(stale ? 0.15 : 1)
                    .brightness(stale ? -0.12 : 0)
                    .padding(.top, 7)
                    .opacity(gone ? 0 : 1)
                    .offset(y: gone && !still ? 30 : 0)
                // The hook it hangs on.
                Capsule()
                    .fill(LinearGradient(colors: [Color(red: 0.98, green: 0.84, blue: 0.5), Color(red: 0.6, green: 0.42, blue: 0.13)],
                                         startPoint: .top, endPoint: .bottom))
                    .frame(width: 8, height: 17)
                    .shadow(color: .black.opacity(0.45), radius: 1.5, y: 2)
            }
            .frame(width: 30)
            .accessibilityHidden(true)
            layout {
                VStack(alignment: .leading, spacing: 1) {
                    if isThisPhone(t) {
                        Text("THIS PHONE")
                            .font(Typeface.body(11, .bold, relativeTo: .caption2))
                            .tracking(1.2)
                            .foregroundStyle(Stock.manila)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(Stock.ink))
                    }
                    Text(t.name).font(Typeface.body(16, .semibold)).foregroundStyle(Stock.ink)
                    Text("Can \(t.scopes.map(Self.label).joined(separator: ", "))")
                        .font(Typeface.body(13))
                        .foregroundStyle(Stock.ink)
                    Text([used, stale ? "over 30 days idle" : nil, t.expiresAt.map { "expires \(Format.day($0))" }]
                        .compactMap { $0 }.joined(separator: " · "))
                        .font(Typeface.body(13))
                        .foregroundStyle(Stock.faint)
                    Text("\(t.prefix)…")
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(Stock.faint)
                        .textSelection(.enabled)
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                Button("Revoke") { revoking = t }
                    .font(Typeface.body(14, .semibold, relativeTo: .subheadline))
                    .foregroundStyle(Color(red: 0.66, green: 0.08, blue: 0.08))
                    .frame(minWidth: 52, minHeight: 44)
                    .contentShape(Rectangle())
                    .disabled(gone)
            }
            .padding(.leading, 12)
            .padding(.trailing, 6)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Stock.manila))
            .opacity(gone ? 0.7 : 1)
            .overlay {
                if gone {
                    RubberStamp(text: "Revoked", color: Color(red: 0.66, green: 0.08, blue: 0.08))
                        .scaleEffect(1.8)
                        .transition(still ? .opacity : .scale(scale: 2.4).combined(with: .opacity))
                }
            }
            .rotationEffect(.degrees(gone && !still ? 3 : 0))
        }
    }

    static func label(_ scope: String) -> String {
        switch scope {
        case "read": "read"
        case "write": "log"
        case "approve": "approve"
        case "admin": "change settings"
        default: scope
        }
    }

    private func load() async {
        guard let api = session.api else { return }
        do {
            page = try await api.get("admin/tokens")
            loadError = nil
        } catch {
            session.handle(error)
            loadError = error
        }
    }

    private func revoke(_ t: TokensPage.Token) async {
        guard let api = session.api else { return }
        do {
            try await api.page("admin/tokens", "revoke", fields: ["tokenId": .one(t.id)])
            Haptics.warning()
            withAnimation(.easeOut(duration: 0.25)) { revoked = t.id }
            try? await Task.sleep(for: .seconds(1))
            await load()
            revoked = nil
        } catch {
            session.handle(error)
            errorText = error.localizedDescription
        }
    }
}

private struct NewTokenSheet: View {
    var onCreated: (CreatedToken) -> Void
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @Environment(\.ledgerAccent) private var accent
    @State private var name = ""
    @State private var scopes: Set<String> = ["read"]
    @State private var expiry = ""
    @State private var busy = false
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    LineField(placeholder: "Name it: Claude, my laptop…", text: $name, large: true)
                    VStack(alignment: .leading, spacing: 10) {
                        Overline(text: "It can")
                        CardStack {
                            scopeRow("read", "Read", "Purchases, Activity, Safe to Spend.")
                            scopeRow("write", "Log purchases", "Record what you bought, or ask first.")
                            scopeRow("approve", "Approve", "Decide requests waiting on you.")
                        }
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        Overline(text: "Expires")
                        Picker("Expires", selection: $expiry) {
                            Text("Never").tag("")
                            Text("30 days").tag("30")
                            Text("90 days").tag("90")
                            Text("A year").tag("365")
                        }
                        .pickerStyle(.segmented)
                    }
                    if let errorText { Text(errorText).font(Typeface.body(14)).foregroundStyle(Palette.deny) }
                    SubmitButton(title: "Create token", busy: busy, enabled: !name.trimmingCharacters(in: .whitespaces).isEmpty && !scopes.isEmpty) {
                        Task { await create() }
                    }
                }
                .padding(20)
            }
            .paperBackground()
            .navigationTitle("New token")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } } }
        }
    }

    private func scopeRow(_ id: String, _ title: String, _ hint: String) -> some View {
        Button {
            if scopes.contains(id) { scopes.remove(id) } else { scopes.insert(id) }
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(Typeface.body(17)).foregroundStyle(Palette.ink)
                    Text(hint).font(Typeface.body(13)).foregroundStyle(Palette.ink3)
                }
                Spacer()
                Image(systemName: scopes.contains(id) ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(scopes.contains(id) ? accent : Palette.ink4)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
    }

    private func create() async {
        guard let api = session.api else { return }
        busy = true
        defer { busy = false }
        var f: [String: FormValue] = ["name": .one(name), "scopes": .many(scopes.sorted())]
        if !expiry.isEmpty { f["expiresInDays"] = .one(expiry) }
        do {
            let r = try await api.page("admin/tokens", "create", fields: f, as: CreatedTokenResult.self)
            if let made = r?.created {
                Haptics.success()
                dismiss()
                onCreated(made)
            }
        } catch {
            session.handle(error)
            errorText = error.localizedDescription
        }
    }
}

/// The secret, once: copy it now, it won't be shown again.
private struct SecretSheet: View {
    let token: CreatedToken
    let server: String
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false

    var body: some View {
        NavigationStack {
            ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Miniature(name: "key", size: 190)
                    .frame(height: 100)
                    .frame(maxWidth: .infinity)
                Text("Copy it now. It's shown this once, and can't be seen again.")
                    .font(Typeface.body(15))
                    .foregroundStyle(Palette.ink2)
                Text(token.secret)
                    .font(.system(.body, design: .monospaced).weight(.medium))
                    .foregroundStyle(Stock.ink)
                    .textSelection(.enabled)
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Stock.manila)
                        .shadow(color: .black.opacity(0.14), radius: 5, y: 3))
                Button {
                    UIPasteboard.general.setItems([[UIPasteboard.typeAutomatic: token.secret]],
                                                  options: [.expirationDate: Date.now.addingTimeInterval(120)])
                    copied = true
                    Haptics.success()
                } label: { Text(copied ? "Copied (clears in 2 minutes)" : "Copy token") }
                    .buttonStyle(InkButtonStyle())
            }
            .padding(20)
            }
            .paperBackground()
            .navigationTitle(token.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .interactiveDismissDisabled(!copied)
    }
}

nonisolated struct CreatedToken: Decodable, Sendable, Identifiable {
    let secret: String
    let prefix: String
    let name: String
    var id: String { prefix }
}

nonisolated struct CreatedTokenResult: Decodable, Sendable {
    let created: CreatedToken?
}

nonisolated struct TokensPage: Decodable, Sendable {
    struct Token: Decodable, Sendable, Identifiable {
        let id: String
        let name: String
        let prefix: String
        let scopes: [String]
        let createdAt: Date
        let lastUsedAt: Date?
        let expiresAt: Date?
    }
    let tokens: [Token]
}

/// Delete the workspace: owner-only, bound to this workspace, and only once
/// its name is typed exactly. Everything in it goes, for everyone.
struct DeleteWorkspaceSheet: View {
    let me: Me
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var typed = ""
    @State private var busy = false
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    notice
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Type \(me.workspace.name) to confirm.")
                            .font(Typeface.body(15, .semibold))
                            .foregroundStyle(Palette.ink)
                        TextField(me.workspace.name, text: $typed)
                            .font(Typeface.body(18))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .padding(14)
                            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.surface))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(matches ? Palette.deny : Palette.hairlineStrong, lineWidth: matches ? 2 : 1))
                    }
                    if let errorText { Text(errorText).font(Typeface.body(14)).foregroundStyle(Palette.deny) }
                    Button(role: .destructive) { Task { await delete() } } label: {
                        HStack { if busy { ProgressView().tint(.white) }; Text("Delete \(me.workspace.name)") }
                            .font(Typeface.body(18, .semibold))
                            .foregroundStyle(.white)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .frame(maxWidth: .infinity, minHeight: 54)
                            .background(Capsule().fill(Color(red: 0.72, green: 0.1, blue: 0.11)))
                    }
                    .disabled(busy || !matches)
                    .opacity(matches ? 1 : 0.4)
                }
                .padding(20)
            }
            .paperBackground()
            .navigationTitle("Delete workspace")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } } }
        }
    }

    private var matches: Bool { typed.trimmingCharacters(in: .whitespaces) == me.workspace.name }

    /// What goes, set out like the foot of a closing account.
    private var notice: some View {
        VStack(alignment: .leading, spacing: 0) {
            Rectangle().fill(Palette.deny).frame(height: 4).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 10) {
                Text("This permanently removes \(me.workspace.name).")
                    .font(Typeface.display(24, relativeTo: .title2))
                    .foregroundStyle(Palette.ink)
                    .padding(.bottom, 4)
                ForEach(["Every purchase", "Every bucket and budget", "Every statement",
                         me.members.count == 1 ? "Its one member" : "All \(me.members.count) members"], id: \.self) { line in
                    Rule()
                    Text(line).font(Typeface.body(17)).foregroundStyle(Palette.ink)
                }
                Rule(strong: true)
                Text("It can't be undone, and it's gone for everyone.")
                    .font(Typeface.body(17, .semibold))
                    .foregroundStyle(Palette.deny)
            }
            .padding(18)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surface)
        .shadow(color: .black.opacity(0.12), radius: 7, y: 4)
    }

    private func delete() async {
        guard let api = session.api else { return }
        busy = true
        defer { busy = false }
        do {
            try await api.page("admin/workspace", "deleteWorkspace",
                               fields: ["workspaceId": .one(me.workspace.id), "confirmName": .one(typed.trimmingCharacters(in: .whitespaces))])
            Haptics.warning()
            dismiss()
            // The token belonged to a membership that no longer exists.
            await session.signOut()
        } catch {
            session.handle(error)
            errorText = error.localizedDescription
        }
    }
}
