import SwiftUI

/// An owner's view of one member: their role, whether they can get in, and
/// the rule their purchases go through. Settings → Members on the web, with
/// the server's own checks (the last owner can't step down, a disabled member
/// can't be made owner, someone must be able to approve).
struct MemberEditSheet: View {
    let memberId: String
    let currency: String
    var onChanged: () -> Void = {}

    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @Environment(\.ledgerAccent) private var accent
    @State private var page: AdminMembersPage?
    @State private var loadError: Error?
    @State private var errorText: String?
    @State private var busy = false
    @State private var confirmDisable = false

    // The policy being edited.
    @State private var mode = "none"
    @State private var threshold = ""
    @State private var bucketCharges = "inherit"
    @State private var ownBucketsOnly = false
    @State private var routing = "any_of"
    @State private var approvers: Set<String> = []

    private var member: AdminMembersPage.Member? { page?.members.first { $0.id == memberId } }

    var body: some View {
        NavigationStack {
            ScrollView {
                LoadGate(value: page, error: loadError) { p in
                    if let m = member { content(m, p) }
                }
                .padding(20)
            }
            .paperBackground()
            .navigationTitle(member?.displayName ?? "Member")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
            }
            .task { await load() }
            .confirmationDialog("Turn off \(member?.displayName ?? "their") access?", isPresented: $confirmDisable,
                                titleVisibility: .visible) {
                Button("Turn off access", role: .destructive) { Task { await setStatus(disabled: true) } }
            } message: {
                Text("They're signed out everywhere and can't get back in until you turn it on again. Their history stays.")
            }
        }
    }

    @ViewBuilder
    private func content(_ m: AdminMembersPage.Member, _ p: AdminMembersPage) -> some View {
        let isSelf = m.id == p.viewerMemberId
        VStack(alignment: .leading, spacing: 24) {
            VStack(alignment: .leading, spacing: 10) {
                Overline(text: "Role and access").padding(.horizontal, 4)
                CardStack {
                    SwitchRow(title: "Owner",
                              hint: "Owners change settings, budgets and rules, and can approve. Several owners at once is fine; that's how you hand over.",
                              isOn: Binding(get: { m.role == "owner" }, set: { on in Task { await setRole(owner: on) } }),
                              disabled: busy || m.status != "active")
                    if !isSelf {
                        SwitchRow(title: "Can sign in",
                                  hint: m.status == "active" ? "Turn off to remove their access without losing their history."
                                                             : "Their access is off. Turn it on to let them back in.",
                                  isOn: Binding(get: { m.status == "active" }, set: { on in
                                      if on { Task { await setStatus(disabled: false) } } else { confirmDisable = true }
                                  }),
                                  disabled: busy)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                Overline(text: "Their purchases").padding(.horizontal, 4)
                Picker("Approval", selection: $mode) {
                    Text("No approval").tag("none")
                    Text("Above an amount").tag("threshold")
                    Text("Always").tag("always")
                }
                .pickerStyle(.segmented)
                if mode == "threshold" {
                    HStack {
                        Text("Ask above").foregroundStyle(Palette.ink3)
                        Spacer()
                        TextField("50.00", text: $threshold)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .monospacedDigit()
                            .onChange(of: threshold) { _, v in
                                let c = NewPurchaseSheet.sanitize(v)
                                if c != v { threshold = c }
                            }
                    }
                    .font(Typeface.body(17))
                    .padding(.vertical, 10)
                    Rule()
                }

                if mode != "none" {
                    Overline(text: "Charged to a bucket").padding(.top, 10)
                    Picker("Bucket charges", selection: $bucketCharges) {
                        Text("Workspace default").tag("inherit")
                        Text("Skip").tag("skip")
                        Text("Ask").tag("require")
                    }
                    .pickerStyle(.segmented)
                    Text(bucketHint(p))
                        .font(Typeface.body(13))
                        .foregroundStyle(Palette.ink3)

                    Overline(text: "Who approves").padding(.top, 10)
                    Picker("Routing", selection: $routing) {
                        Text("Any of these").tag("any_of")
                        Text("One person").tag("specific")
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: routing) { _, r in
                        if r == "specific", approvers.count > 1, let first = approvers.sorted().first { approvers = [first] }
                    }
                    CardStack {
                        ForEach(p.members.filter { $0.id != m.id && $0.status == "active" }) { a in
                            Button {
                                if routing == "specific" { approvers = [a.id] }
                                else if approvers.contains(a.id) { approvers.remove(a.id) } else { approvers.insert(a.id) }
                            } label: {
                                HStack {
                                    Text(a.displayName).font(Typeface.body(17)).foregroundStyle(Palette.ink)
                                    if a.role == "owner" { StateChip(text: "Owner", color: accent, filled: true) }
                                    Spacer()
                                    Image(systemName: approvers.contains(a.id) ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(approvers.contains(a.id) ? accent : Palette.ink4)
                                }
                                .padding(.horizontal, 16)
                                .padding(.vertical, 12)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(RowPressStyle())
                        }
                    }
                }

                CardStack {
                    SwitchRow(title: "Only their own buckets",
                              hint: "They can charge purchases only to buckets they hold, and going past what's in one falls back to the rule above. This is how an allowance works.",
                              isOn: $ownBucketsOnly)
                }
                .padding(.top, 6)

                if let errorText {
                    Text(errorText).font(Typeface.body(14)).foregroundStyle(Palette.deny)
                }
                SubmitButton(title: "Save the rule", busy: busy, enabled: true) { Task { await savePolicy() } }
                    .padding(.top, 6)
            }
        }
    }

    private func bucketHint(_ p: AdminMembersPage) -> String {
        switch bucketCharges {
        case "skip": "A purchase charged to a bucket goes through without asking."
        case "require": "A purchase charged to a bucket is asked about like any other."
        default: p.workspaceSkipsBucketCharges ? "Workspace default: bucket charges go through without asking."
                                               : "Workspace default: bucket charges are asked about like any other."
        }
    }

    private func load() async {
        guard let api = session.api else { return }
        do {
            let p: AdminMembersPage = try await api.get("admin/members")
            page = p
            loadError = nil
            if let pol = p.members.first(where: { $0.id == memberId })?.policy {
                mode = pol.mode
                threshold = pol.threshold_minor.map { MoneyField.decimal($0, currency) } ?? ""
                bucketCharges = pol.bucket_charges ?? "inherit"
                ownBucketsOnly = pol.own_buckets_only ?? false
                routing = pol.routing?.mode ?? "any_of"
                approvers = Set(pol.routing?.approver_ids ?? [])
            }
        } catch {
            session.handle(error)
            loadError = error
        }
    }

    private func run(_ action: String, _ fields: [String: FormValue]) async {
        guard let api = session.api else { return }
        busy = true
        defer { busy = false }
        do {
            try await api.page("admin/members", action, fields: fields)
            errorText = nil
            Haptics.success()
            onChanged()
            await load()
        } catch {
            session.handle(error)
            errorText = error.localizedDescription
            Haptics.error()
        }
    }

    private func setRole(owner: Bool) async {
        await run("setMemberRole", ["memberId": .one(memberId), "owner": .one(owner ? "true" : "false")])
        await session.refreshMe()
    }

    private func setStatus(disabled: Bool) async {
        await run("setMemberStatus", ["memberId": .one(memberId), "disabled": .one(disabled ? "true" : "false")])
    }

    private func savePolicy() async {
        var f: [String: FormValue] = [
            "memberId": .one(memberId), "mode": .one(mode), "bucketCharges": .one(bucketCharges),
            "bucketScope": .one(ownBucketsOnly ? "own" : "any"), "routingMode": .one(routing),
            "approverIds": .many(approvers.sorted())
        ]
        if mode == "threshold" { f["threshold"] = .one(threshold) }
        await run("policy", f)
    }
}

nonisolated struct AdminMembersPage: Decodable, Sendable {
    struct Policy: Decodable, Sendable {
        struct Routing: Decodable, Sendable {
            let mode: String
            let approver_ids: [String]
        }
        let mode: String
        let threshold_minor: Int?
        let bucket_charges: String?
        let own_buckets_only: Bool?
        let routing: Routing?
    }
    struct Member: Decodable, Sendable, Identifiable {
        let id: String
        let displayName: String
        let role: String
        let status: String
        let policy: Policy
    }
    let isOwner: Bool
    let viewerMemberId: String
    let workspaceSkipsBucketCharges: Bool
    let members: [Member]
}
