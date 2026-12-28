import SwiftUI

/// Settings → Bank sync: card and bank transactions pulled in through
/// SimpleFIN, read-only and one way. New lines land in Reconcile; nothing
/// reaches the ledger until someone says so. Owners manage it.
struct BankSyncScreen: View {
    @Environment(Session.self) private var session
    @Environment(\.ledgerAccent) private var accent
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var page: BankPage?
    @State private var loadError: Error?
    @State private var note: String?
    @State private var errorText: String?
    @State private var busy: String?
    @State private var connecting = false
    @State private var enabling: BankPage.FeedAccount?
    @State private var addingRule = false
    @State private var disconnecting: BankPage.Connection?

    var body: some View {
        ScrollView {
            LoadGate(value: page, error: loadError) { p in content(p) }
                .padding(20)
        }
        .paperBackground()
        .navigationTitle("Bank sync")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .pullToRefresh { _ in await load() }
        .sheet(isPresented: $connecting) { ConnectBankSheet { Task { await load() } } }
        .sheet(item: $enabling) { a in
            if let p = page {
                EnableAccountSheet(account: a, page: p) { Task { await load() } }
            }
        }
        .sheet(isPresented: $addingRule) {
            if let p = page { BankRuleSheet(page: p) { Task { await load() } } }
        }
        .confirmationDialog("Disconnect \(disconnecting?.label ?? "this connection")?",
                            isPresented: Binding(get: { disconnecting != nil }, set: { if !$0 { disconnecting = nil } }),
                            titleVisibility: .visible, presenting: disconnecting) { c in
            Button("Disconnect", role: .destructive) {
                Task { await act("disconnect", ["connectionId": .one(c.id)]) }
            }
        } message: { _ in
            Text("The stored credential is destroyed and syncing stops. Lines already synced stay in Reconcile. To also cut access at the source, disable this app at SimpleFIN Bridge.")
        }
    }

    @ViewBuilder
    private func content(_ p: BankPage) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            socket(p)

            VStack(alignment: .leading, spacing: 4) {
                Text("Read-only, one way")
                    .font(Typeface.body(16, .semibold))
                    .foregroundStyle(Palette.ink)
                Text("Lines from your bank arrive in Reconcile, through SimpleFIN. Nothing here can move money, and nothing reaches the ledger until someone says so.")
                    .font(Typeface.body(13))
                    .foregroundStyle(Palette.ink3)
            }
            .padding(.horizontal, 4)

            if let note { Text(note).font(Typeface.body(14)).foregroundStyle(Palette.ink2) }
            if let errorText { Text(errorText).font(Typeface.body(14)).foregroundStyle(Palette.deny) }

            ForEach(p.connections.filter { $0.status != "disconnected" }) { c in connection(c, p) }

            if p.isOwner && p.secretsConfigured {
                Button { connecting = true } label: { Label("Connect a bank", systemImage: "plus") }
                    .buttonStyle(OutlineButtonStyle(tint: accent))
                    .font(Typeface.body(16, .semibold))
            }

            if p.secretsConfigured || !p.rules.isEmpty { rules(p) }

            if !p.runs.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Overline(text: "Recent syncs").padding(.horizontal, 4)
                    VStack(spacing: 0) {
                        ForEach(p.runs.prefix(6)) { r in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(r.startedAt.formatted(.relative(presentation: .named)))
                                        .font(Typeface.body(15)).foregroundStyle(Palette.ink)
                                    Text("\(r.inserted ?? 0) new · \(r.matched ?? 0) matched · \(r.duplicates ?? 0) already here")
                                        .font(Typeface.body(13)).foregroundStyle(Palette.ink3)
                                }
                                Spacer()
                                StateChip(text: r.status.capitalized,
                                          color: r.status == "ok" ? Palette.approve : r.status == "running" ? Palette.pending : Palette.deny,
                                          filled: true)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            if r.id != p.runs.prefix(6).last?.id { Rule().padding(.horizontal, 16) }
                        }
                    }
                    .paperSheet()
                }
            }
        }
    }

    private func statusLabel(_ s: String) -> (String, Color) {
        switch s {
        case "active": ("Connected", Palette.approve)
        case "revoked": ("Access revoked", Palette.deny)
        case "disconnected": ("Disconnected", Palette.ink3)
        default: ("Needs attention", Palette.pending)
        }
    }

    private enum Link { case on, off, attention }

    /// The plug says it: home with the lamp lit, lying out, or half way in.
    private func socket(_ p: BankPage) -> some View {
        let live = p.connections.filter { $0.status != "disconnected" }
        let (link, title, line): (Link, String, String) =
            if !p.secretsConfigured {
                (.off, "Switched off on your server", "Bank details are only ever stored encrypted, so the server needs a SECRETS_KEY first. Whoever runs it can set one.")
            } else if live.isEmpty {
                (.off, "No bank connected", p.isOwner ? "Connect one and its lines arrive on their own." : "An owner can connect one.")
            } else if let bad = live.first(where: { $0.status != "active" }) {
                (.attention, bad.status == "revoked" ? "Access revoked" : "Needs attention", bad.label ?? bad.host ?? "SimpleFIN")
            } else {
                (.on, "Connected", live.compactMap(\.lastSuccessAt).max().map { "Last synced \($0.formatted(.relative(presentation: .named)))" } ?? "Not synced yet")
            }
        let name = switch link {
        case .on: "desk-plug-on"
        case .off: "desk-plug-off"
        case .attention: "desk-plug-attention"
        }
        return VStack(spacing: 6) {
            Image(name)
                .resizable()
                .scaledToFit()
                .frame(height: 180)
                .id(name)
                .transition(.opacity)
                .accessibilityHidden(true)
            Text(title)
                .font(Typeface.display(22, relativeTo: .title3))
                .foregroundStyle(link == .attention ? Palette.pending : Palette.ink)
            Text(line)
                .font(Typeface.body(14))
                .foregroundStyle(Palette.ink3)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .animation(.easeOut(duration: 0.3), value: name)
    }

    private func connection(_ c: BankPage.Connection, _ p: BankPage) -> some View {
        let (label, color) = statusLabel(c.status)
        // With one connection the plug above already says how it stands.
        let alone = p.secretsConfigured && p.connections.filter { $0.status != "disconnected" }.count == 1
        return VStack(alignment: .leading, spacing: 10) {
            // The chip drops under the name rather than breaking its own words.
            let head = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(alignment: .top))
            head {
                VStack(alignment: .leading, spacing: 3) {
                    Text(c.label ?? c.host ?? "SimpleFIN").font(Typeface.body(17, .semibold)).foregroundStyle(Palette.ink)
                    if !alone {
                        Text(c.lastSuccessAt.map { "Last synced \($0.formatted(.relative(presentation: .named)))" } ?? "Not synced yet")
                            .font(Typeface.body(13)).foregroundStyle(Palette.ink3)
                    }
                }
                if !typeSize.isAccessibilitySize { Spacer() }
                if !alone { StateChip(text: label, color: color, filled: true) }
            }
            if let err = c.lastError {
                Text(err).font(Typeface.body(13)).foregroundStyle(Palette.deny)
            }
            VStack(spacing: 0) {
                if c.accounts.isEmpty {
                    Text("No accounts reported yet. Link some at SimpleFIN Bridge, then tap Sync now.")
                        .font(Typeface.body(14)).foregroundStyle(Palette.ink3).padding(16)
                }
                ForEach(c.accounts) { a in
                    if a.id != c.accounts.first?.id { Rule().padding(.horizontal, 16) }
                    account(a, c, p)
                }
            }
            .paperSheet()
            if p.isOwner {
                HStack(spacing: 12) {
                    Button { Task { await act("sync", ["connectionId": .one(c.id)]) } } label: {
                        HStack(spacing: 6) {
                            if busy == "sync" { ProgressView() }
                            Text("Sync now")
                        }
                    }
                    .buttonStyle(OutlineButtonStyle())
                    .font(Typeface.body(15, .semibold))
                    .disabled(busy != nil || c.status == "revoked")
                    Spacer()
                    Button("Disconnect", role: .destructive) { disconnecting = c }
                        .font(Typeface.body(15, .semibold))
                        .foregroundStyle(Palette.deny)
                }
            }
        }
    }

    private func account(_ a: BankPage.FeedAccount, _ c: BankPage.Connection, _ p: BankPage) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 3) {
                Text(a.name).font(Typeface.body(16)).foregroundStyle(Palette.ink)
                Text([a.institution ?? "Account", a.unsupportedReason].compactMap { $0 }.joined(separator: " · "))
                    .font(Typeface.body(13)).foregroundStyle(Palette.ink3)
                if let b = a.balanceMinor {
                    Text(Format.money(b, a.currency ?? p.currency))
                        .font(Typeface.body(17, .semibold)).monospacedDigit().foregroundStyle(Palette.ink)
                }
                if a.enabled {
                    Text(a.visibility == "shared" ? "Shared with everyone"
                         : a.holderMemberId == p.viewerId ? "Only you see its lines"
                         : "Only \(a.holderName ?? "the cardholder") sees its lines")
                        .font(Typeface.body(12)).foregroundStyle(Palette.ink3)
                }
            }
            Spacer()
            if p.isOwner && a.unsupportedReason == nil && c.status != "revoked" {
                if a.enabled {
                    Button("Pause") {
                        Task { await act("toggle", ["feedAccountId": .one(a.id), "enabled": .one("false")]) }
                    }
                    .font(Typeface.body(14, .semibold))
                    .foregroundStyle(Palette.approve)
                    .frame(minHeight: 44)
                } else {
                    Button("Sync this") { enabling = a }
                        .font(Typeface.body(14, .semibold))
                        .foregroundStyle(accent)
                        .frame(minHeight: 44)
                }
            } else if a.enabled {
                Text("Syncing").font(Typeface.body(12)).foregroundStyle(Palette.approve)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private func rules(_ p: BankPage) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Rules", count: p.rules.isEmpty ? nil : p.rules.count) {
                if p.isOwner {
                    Button { addingRule = true } label: {
                        Label("Rule", systemImage: "plus").font(Typeface.body(15, .medium)).foregroundStyle(accent)
                    }
                    .buttonStyle(.plain)
                    .padding(.trailing, p.rules.isEmpty ? 0 : 8)
                }
            }
            Text("Applied to each new line that doesn't match a purchase. The first matching rule wins.")
                .font(Typeface.body(13)).foregroundStyle(Palette.ink3).padding(.horizontal, 4)
            if !p.rules.isEmpty {
                VStack(spacing: 0) {
                    ForEach(p.rules) { r in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Description \(r.match.replacingOccurrences(of: "_", with: " ")) \u{201C}\(r.pattern)\u{201D}")
                                    .font(Typeface.body(15)).foregroundStyle(Palette.ink)
                                Text(r.action == "ignore" ? "Set aside"
                                     : "File under \(p.categories.first { $0.id == r.categoryId }?.name ?? "a category")\(r.renameTo.map { " as \u{201C}\($0)\u{201D}" } ?? "")")
                                    .font(Typeface.body(13)).foregroundStyle(Palette.ink3)
                                Text("\(r.hitCount ?? 0) \(r.hitCount == 1 ? "line" : "lines") so far")
                                    .font(Typeface.body(12)).foregroundStyle(Palette.ink4)
                            }
                            Spacer()
                            if p.isOwner {
                                Button { Task { await act("deleteRule", ["ruleId": .one(r.id)]) } } label: {
                                    Image(systemName: "trash").foregroundStyle(Palette.deny)
                                        .frame(width: 44, height: 44)
                                }
                                .accessibilityLabel("Delete rule")
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        if r.id != p.rules.last?.id { Rule().padding(.horizontal, 16) }
                    }
                }
                .paperSheet()
                if p.isOwner {
                    Button("Apply rules to waiting lines") { Task { await act("reapply", [:]) } }
                        .font(Typeface.body(15, .semibold))
                        .foregroundStyle(accent)
                        .padding(.horizontal, 4)
                }
            }
        }
    }

    private func load() async {
        guard let api = session.api else { return }
        do {
            page = try await api.get("admin/bank")
            loadError = nil
        } catch {
            session.handle(error)
            loadError = error
        }
    }

    private func act(_ action: String, _ fields: [String: FormValue]) async {
        guard let api = session.api else { return }
        busy = action
        defer { busy = nil }
        do {
            let r = try await api.page("admin/bank", action, fields: fields, as: BankActionResult.self)
            errorText = nil
            if let s = r?.synced {
                note = "Synced: \(s.inserted) new \(s.inserted == 1 ? "line" : "lines"), \(s.matched) matched to purchases." + (s.warning.map { " \($0)" } ?? "")
            } else if let n = r?.reapplied {
                note = "Rules answered \(n) waiting \(n == 1 ? "line" : "lines")."
            }
            Haptics.success()
            await load()
        } catch {
            session.handle(error)
            errorText = error.localizedDescription
        }
    }
}

private struct ConnectBankSheet: View {
    var onDone: () -> Void
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var token = ""
    @State private var label = ""
    @State private var busy = false
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("1. Open SimpleFIN Bridge and link your banks and cards there.\n2. Create a setup token for this app and paste it below. It works once.\n3. Pick which accounts to sync. None sync until you do.")
                        .font(Typeface.body(15))
                        .foregroundStyle(Palette.ink2)
                    Button("Open SimpleFIN Bridge") {
                        if let u = URL(string: "https://beta-bridge.simplefin.org/simplefin/create") { openURL(u) }
                    }
                    .font(Typeface.body(15, .semibold))
                    TextField("Setup token", text: $token, axis: .vertical)
                        .font(.system(size: 15, design: .monospaced))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .lineLimit(2...5)
                        .padding(14)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Palette.surface))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Palette.hairlineStrong))
                    LineField(placeholder: "Name it (optional): Our banks", text: $label)
                    if let errorText { Text(errorText).font(Typeface.body(14)).foregroundStyle(Palette.deny) }
                    SubmitButton(title: "Connect", busy: busy, enabled: !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) {
                        Task { await connect() }
                    }
                }
                .padding(20)
            }
            .paperBackground()
            .navigationTitle("Connect a bank")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } } }
        }
    }

    private func connect() async {
        guard let api = session.api else { return }
        busy = true
        defer { busy = false }
        do {
            try await api.page("admin/bank", "connect", fields: [
                "setupToken": .one(token.trimmingCharacters(in: .whitespacesAndNewlines)), "label": .one(label)])
            Haptics.success()
            onDone()
            dismiss()
        } catch {
            session.handle(error)
            errorText = error.localizedDescription
        }
    }
}

private struct EnableAccountSheet: View {
    let account: BankPage.FeedAccount
    let page: BankPage
    var onDone: () -> Void
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var holder = ""
    @State private var visibility = "holder"
    @State private var link = ""
    @State private var busy = false
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Whose card", selection: $holder) {
                        ForEach(page.members, id: \.id) { m in
                            Text(m.id == page.viewerId ? "\(m.name) (you)" : m.name).tag(m.id)
                        }
                    }
                    Picker("Who sees its transactions", selection: $visibility) {
                        Text("Only the cardholder").tag("holder")
                        Text("Everyone (joint account)").tag("shared")
                    }
                } footer: {
                    Text("A gift bought on a card stays the cardholder's business unless the account is shared.")
                }
                if !page.accounts.isEmpty {
                    Section("Statement account") {
                        Picker("Matches statements for", selection: $link) {
                            Text("None").tag("")
                            ForEach(page.accounts, id: \.id) { a in
                                Text([a.name, a.last4.map { "··\($0)" }].compactMap { $0 }.joined(separator: " ")).tag(a.id)
                            }
                        }
                    }
                }
                if let errorText { Section { Text(errorText).foregroundStyle(Palette.deny) } }
            }
            .scrollContentBackground(.hidden)
            .paperBackground()
            .font(Typeface.body(16))
            .navigationTitle(account.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Sync") { Task { await save() } }.buttonStyle(.glassProminent).disabled(busy)
                }
            }
            .onAppear { if holder.isEmpty { holder = page.viewerId } }
        }
    }

    private func save() async {
        guard let api = session.api else { return }
        busy = true
        defer { busy = false }
        do {
            try await api.page("admin/bank", "toggle", fields: [
                "feedAccountId": .one(account.id), "enabled": .one("true"), "holderMemberId": .one(holder),
                "visibility": .one(visibility), "accountId": .one(link)])
            Haptics.success()
            onDone()
            dismiss()
        } catch {
            session.handle(error)
            errorText = error.localizedDescription
        }
    }
}

private struct BankRuleSheet: View {
    let page: BankPage
    var onDone: () -> Void
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var match = "contains"
    @State private var pattern = ""
    @State private var direction = "out"
    @State private var action = "categorize"
    @State private var categoryId = ""
    @State private var renameTo = ""
    @State private var busy = false
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("When the description") {
                    Picker("Match", selection: $match) {
                        Text("contains").tag("contains")
                        Text("starts with").tag("starts_with")
                        Text("is exactly").tag("equals")
                    }
                    TextField("Text, e.g. NETFLIX", text: $pattern)
                        .textInputAutocapitalization(.characters)
                    Picker("Money", selection: $direction) {
                        Text("Going out").tag("out")
                        Text("Coming in").tag("in")
                        Text("Either").tag("any")
                    }
                }
                Section("Then") {
                    Picker("Do", selection: $action) {
                        Text("File it under").tag("categorize")
                        Text("Set it aside").tag("ignore")
                    }
                    if action == "categorize" {
                        Picker("Category", selection: $categoryId) {
                            Text("Choose").tag("")
                            ForEach(page.categories, id: \.id) { c in Text([c.icon?.inColour, c.name].compactMap { $0 }.joined(separator: " ")).tag(c.id) }
                        }
                        TextField("Rename to (optional)", text: $renameTo)
                    }
                }
                if let errorText { Section { Text(errorText).foregroundStyle(Palette.deny) } }
            }
            .scrollContentBackground(.hidden)
            .paperBackground()
            .font(Typeface.body(16))
            .navigationTitle("New rule")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") { Task { await save() } }
                        .buttonStyle(.glassProminent)
                        .disabled(busy || pattern.trimmingCharacters(in: .whitespaces).isEmpty
                                  || (action == "categorize" && categoryId.isEmpty))
                }
            }
        }
    }

    private func save() async {
        guard let api = session.api else { return }
        busy = true
        defer { busy = false }
        var f: [String: FormValue] = ["match": .one(match), "pattern": .one(pattern), "direction": .one(direction),
                                      "action": .one(action)]
        if action == "categorize" {
            f["categoryId"] = .one(categoryId)
            if !renameTo.isEmpty { f["renameTo"] = .one(renameTo) }
        }
        do {
            try await api.page("admin/bank", "addRule", fields: f)
            Haptics.success()
            onDone()
            dismiss()
        } catch {
            session.handle(error)
            errorText = error.localizedDescription
        }
    }
}

nonisolated struct BankActionResult: Decodable, Sendable {
    struct Synced: Decodable, Sendable {
        let inserted: Int
        let matched: Int
        let warning: String?
    }
    let synced: Synced?
    let reapplied: Int?
}

nonisolated struct BankPage: Decodable, Sendable {
    struct Member: Decodable, Sendable { let id: String; let name: String }
    struct FeedAccount: Decodable, Sendable, Identifiable {
        let id: String
        let name: String
        let institution: String?
        let currency: String?
        let enabled: Bool
        let holderMemberId: String?
        let holderName: String?
        let visibility: String?
        let unsupportedReason: String?
        let balanceMinor: Int?
    }
    struct Connection: Decodable, Sendable, Identifiable {
        let id: String
        let label: String?
        let host: String?
        let status: String
        let lastError: String?
        let lastSuccessAt: Date?
        let accounts: [FeedAccount]
    }
    struct Run: Decodable, Sendable, Identifiable {
        let id: String
        let startedAt: Date
        let status: String
        let inserted: Int?
        let matched: Int?
        let duplicates: Int?
    }
    struct Rule: Decodable, Sendable, Identifiable {
        let id: String
        let match: String
        let pattern: String
        let action: String
        let categoryId: String?
        let renameTo: String?
        let hitCount: Int?
    }
    struct Category: Decodable, Sendable { let id: String; let name: String; let icon: String? }
    struct Account: Decodable, Sendable { let id: String; let name: String; let last4: String? }
    let isOwner: Bool
    let secretsConfigured: Bool
    let currency: String
    let viewerId: String
    let members: [Member]
    let connections: [Connection]
    let runs: [Run]
    let rules: [Rule]
    let categories: [Category]
    let accounts: [Account]
}
