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
        } message: { _ in
            Text("Anything using it stops working at once.")
        }
    }

    @ViewBuilder
    private func content(_ p: TokensPage) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("A token lets Claude or another assistant read the ledger, log purchases, or approve, as you. It never gets more than you pick, and can be revoked here any time.")
                .font(Typeface.body(14))
                .foregroundStyle(Palette.ink2)
            if p.tokens.isEmpty {
                Text("No tokens yet.").font(Typeface.body(15)).foregroundStyle(Palette.ink3)
            } else {
                rack(p.tokens)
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

    /// Every key that's out, hanging from the board by its tag.
    private func rack(_ tokens: [TokensPage.Token]) -> some View {
        VStack(spacing: 14) {
            ForEach(tokens) { t in tag(t) }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous)
            .fill(LinearGradient(colors: [Color(red: 0.47, green: 0.29, blue: 0.16), Color(red: 0.27, green: 0.15, blue: 0.08)],
                                 startPoint: .topLeading, endPoint: .bottomTrailing))
            .shadow(color: .black.opacity(0.2), radius: 8, y: 5))
    }

    private func tag(_ t: TokensPage.Token) -> some View {
        let gone = revoked == t.id
        return HStack(alignment: .top, spacing: 10) {
            // The eyelet, and the key that hangs from it until it's revoked.
            VStack(spacing: 0) {
                Circle()
                    .fill(Color(red: 0.27, green: 0.15, blue: 0.08))
                    .frame(width: 11, height: 11)
                    .overlay(Circle().strokeBorder(Color(red: 0.8, green: 0.62, blue: 0.28), lineWidth: 2.5).padding(-2.5))
                Rectangle().fill(Color(red: 0.66, green: 0.16, blue: 0.12)).frame(width: 1.5, height: 12)
                Miniature(name: "key", size: 74)
                    .rotationEffect(.degrees(90))
                    .frame(width: 34, height: 70)
                    .padding(.top, -4)
                    .opacity(gone ? 0 : 1)
                    .offset(y: gone && !still ? 30 : 0)
            }
            .padding(.top, 8)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(t.name)
                    .font(Typeface.body(18, .semibold))
                    .foregroundStyle(Stock.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 10)
                Text("\(t.prefix)…")
                    .font(.system(.footnote, design: .monospaced))
                    .foregroundStyle(Stock.ink)
                Text("Can: \(t.scopes.map(Self.label).joined(separator: ", "))")
                    .font(Typeface.body(14))
                    .foregroundStyle(Stock.faint)
                Text([t.lastUsedAt.map { "Used \($0.formatted(.relative(presentation: .named)))" } ?? "Never used",
                      t.expiresAt.map { "expires \(Format.day($0))" }].compactMap { $0 }.joined(separator: " · "))
                    .font(Typeface.body(13))
                    .foregroundStyle(Stock.faint)
                Button("Revoke") { revoking = t }
                    .font(Typeface.body(15, .semibold))
                    .foregroundStyle(Color(red: 0.66, green: 0.08, blue: 0.08))
                    .frame(minWidth: 44, minHeight: 44)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.top, -10)
                    .disabled(gone)
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Stock.manila))
        .opacity(gone ? 0.7 : 1)
        .overlay {
            if gone {
                RubberStamp(text: "Revoked", color: Color(red: 0.66, green: 0.08, blue: 0.08))
                    .scaleEffect(2)
                    .transition(still ? .opacity : .scale(scale: 1.4).combined(with: .opacity))
            }
        }
        .rotationEffect(.degrees(gone && !still ? 3 : 0))
    }

    static func label(_ scope: String) -> String {
        switch scope {
        case "read": "Read"
        case "write": "Log purchases"
        case "approve": "Approve"
        case "admin": "Manage settings (Ledger app)"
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
            withAnimation(.easeOut(duration: 0.2)) { revoked = t.id }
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
            VStack(alignment: .leading, spacing: 16) {
                Text("This permanently removes \(me.workspace.name): every purchase, bucket, budget, statement and member. It can't be undone, and it's gone for everyone.")
                    .font(Typeface.body(15))
                    .foregroundStyle(Palette.ink2)
                Text("Type \(me.workspace.name) to confirm.").font(Typeface.body(15, .semibold)).foregroundStyle(Palette.ink)
                TextField(me.workspace.name, text: $typed)
                    .font(Typeface.body(18))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Palette.surface))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Palette.hairlineStrong))
                if let errorText { Text(errorText).font(Typeface.body(14)).foregroundStyle(Palette.deny) }
                Button(role: .destructive) { Task { await delete() } } label: {
                    HStack { if busy { ProgressView().tint(.white) }; Text("Delete \(me.workspace.name)") }
                        .font(Typeface.body(18, .semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 54)
                        .background(Capsule().fill(Palette.deny))
                }
                .disabled(busy || typed.trimmingCharacters(in: .whitespaces) != me.workspace.name)
                .opacity(typed.trimmingCharacters(in: .whitespaces) == me.workspace.name ? 1 : 0.45)
                Spacer()
            }
            .padding(20)
            .paperBackground()
            .navigationTitle("Delete workspace")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } } }
        }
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
