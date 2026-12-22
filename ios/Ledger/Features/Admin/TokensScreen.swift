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
                CardStack {
                    ForEach(p.tokens) { t in
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(t.name).font(Typeface.body(17)).foregroundStyle(Palette.ink)
                                Text("\(t.prefix)… · \(t.scopes.map(Self.label).joined(separator: ", "))")
                                    .font(Typeface.body(13))
                                    .foregroundStyle(Palette.ink3)
                                Text([t.lastUsedAt.map { "used \($0.formatted(.relative(presentation: .named)))" } ?? "never used",
                                      t.expiresAt.map { "expires \(Format.day($0))" }].compactMap { $0 }.joined(separator: " · "))
                                    .font(Typeface.body(13))
                                    .foregroundStyle(Palette.ink4)
                            }
                            Spacer()
                            Button("Revoke") { revoking = t }
                                .font(Typeface.body(15, .semibold))
                                .foregroundStyle(Palette.deny)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                    }
                }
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
            await load()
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
            VStack(alignment: .leading, spacing: 16) {
                Text("Copy it now. It's shown this once, and can't be seen again.")
                    .font(Typeface.body(15))
                    .foregroundStyle(Palette.ink2)
                Text(token.secret)
                    .font(.system(size: 15, design: .monospaced))
                    .foregroundStyle(Palette.ink)
                    .textSelection(.enabled)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Palette.surface2))
                Button {
                    UIPasteboard.general.setItems([[UIPasteboard.typeAutomatic: token.secret]],
                                                  options: [.expirationDate: Date.now.addingTimeInterval(120)])
                    copied = true
                    Haptics.success()
                } label: { Text(copied ? "Copied (clears in 2 minutes)" : "Copy token") }
                    .buttonStyle(InkButtonStyle())
                Spacer()
            }
            .padding(20)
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
