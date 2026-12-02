import SwiftUI

/// Settings → Advanced: the workspace's timing, thresholds and limits, and its
/// two policy switches. Numbers save together with Save; switches save as
/// they flip, as on the web. Owners change them; everyone can read them.
struct AdvancedScreen: View {
    @Environment(Session.self) private var session
    @Environment(\.ledgerAccent) private var accent
    @State private var page: AdvancedPage?
    @State private var draft: AdvancedPage?
    @State private var loadError: Error?
    @State private var errorText: String?
    @State private var busy = false
    @State private var saved = 0

    var body: some View {
        ScrollView {
            LoadGate(value: draft, error: loadError) { _ in form }
                .padding(20)
        }
        .paperBackground()
        .navigationTitle("Advanced")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if page?.isOwner == true {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { await save() } }
                        .buttonStyle(.glassProminent)
                        .disabled(busy || draft == page)
                }
            }
        }
        .task { await load() }
        .sensoryFeedback(.success, trigger: saved)
    }

    private func bind(_ key: WritableKeyPath<AdvancedPage, Int>) -> Binding<Int> {
        Binding(get: { draft?[keyPath: key] ?? 0 }, set: { draft?[keyPath: key] = $0 })
    }

    private var hours: (Int) -> String { { $0 == 1 ? "1 hour" : "\($0) hours" } }
    private var days: (Int) -> String { { $0 == 1 ? "1 day" : "\($0) days" } }

    @ViewBuilder
    private var form: some View {
        let owner = page?.isOwner == true
        VStack(alignment: .leading, spacing: 24) {
            group("Timing", "How long things sit before the workspace nudges someone, and how long invitations last.") {
                NumberSetting(title: "Stale after", hint: "How long before nudging an approver.",
                              value: bind(\.staleAfterHours), range: 1...720, unit: hours)
                NumberSetting(title: "Delete window", hint: "How long members can still delete their own purchase. Zero means only an owner can.",
                              value: bind(\.recentDeleteHours), range: 0...720, unit: hours)
                NumberSetting(title: "Invite expires after", hint: "How long an invite code works.",
                              value: bind(\.inviteTtlDays), range: 1...90, unit: days)
                NumberSetting(title: "Max nudges", hint: "How many reminders one waiting request gets.",
                              value: bind(\.maxNudges), range: 0...20)
            }
            group("Approvals and gifts", "When a purchase needs approval again and how long sealed gifts stay hidden.") {
                NumberSetting(title: "Ask again above", hint: "An approved purchase that comes in this much higher goes back for approval.",
                              value: bind(\.reapprovalThresholdPct), range: 0...100, step: 5, unit: { "\($0)%" })
                NumberSetting(title: "Max seal days", hint: "Longest a gift can stay hidden.",
                              value: bind(\.maxSealDays), range: 1...365, unit: days)
                SwitchRow(title: "Settle up",
                          hint: "Show \u{201C}who owes whom\u{201D} on Activity, splitting the period's spending into fair shares.",
                          isOn: flag(\.settleUpEnabled, "settleUpEnabled"), disabled: !owner)
                SwitchRow(title: "Bucket charges skip approval",
                          hint: "Purchases charged straight to a bucket go through without asking, unless a member's rule says otherwise.",
                          isOn: flag(\.bucketChargesSkipApproval, "bucketChargesSkipApproval"), disabled: !owner)
            }
            group("Budgets", "When to warn about overspending and how often to repeat the warning.") {
                NumberSetting(title: "Budget alert at", hint: "Warn when a budget is this far used.",
                              value: bind(\.budgetAlertPct), range: 1...100, step: 5, unit: { "\($0)%" })
                NumberSetting(title: "Alert cooldown", hint: "Minimum time between re-alerts for the same budget.",
                              value: bind(\.budgetAlertCooldownHours), range: 1...720, unit: hours)
            }
            group("Recurring", "How many missed recurring charges to generate after the workspace comes back online.") {
                NumberSetting(title: "Catch-up max", hint: "Higher means a bigger catch-up on return.",
                              value: bind(\.recurringCatchupMax), range: 1...500, step: 5)
            }
            group("Calendar", "How dates and weeks are laid out across the workspace.") {
                HStack {
                    Text("First day of week").font(Typeface.body(17)).foregroundStyle(Palette.ink)
                    Spacer()
                    Picker("First day of week", selection: bind(\.weekStartDay)) {
                        ForEach(page?.weekDays ?? [], id: \.value) { Text($0.label).tag($0.value) }
                    }
                    .tint(Palette.ink)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
            if let errorText {
                Text(errorText).font(Typeface.body(14)).foregroundStyle(Palette.deny)
            }
            if owner {
                SubmitButton(title: "Save", busy: busy, enabled: draft != page) { Task { await save() } }
            } else {
                Text("Only an owner can change these.").font(Typeface.body(14)).foregroundStyle(Palette.ink3)
            }
        }
        .disabled(!owner)
    }

    private func group<C: View>(_ title: String, _ intro: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Overline(text: title).padding(.horizontal, 4)
            Text(intro).font(Typeface.body(13)).foregroundStyle(Palette.ink3).padding(.horizontal, 4)
            CardStack { content() }
        }
    }

    /// A switch saves at once, like the web's; the draft's numbers wait for Save.
    private func flag(_ key: WritableKeyPath<AdvancedPage, Bool>, _ name: String) -> Binding<Bool> {
        Binding(get: { draft?[keyPath: key] ?? false }, set: { on in
            draft?[keyPath: key] = on
            page?[keyPath: key] = on
            Task {
                guard let api = session.api else { return }
                do {
                    try await api.setFlag("workspace", name, on)
                    errorText = nil
                    Haptics.selection()
                } catch {
                    session.handle(error)
                    errorText = error.localizedDescription
                    await load()
                }
            }
        })
    }

    private func load() async {
        guard let api = session.api else { return }
        do {
            let p: AdvancedPage = try await api.get("admin/advanced")
            page = p
            draft = p
            loadError = nil
        } catch {
            session.handle(error)
            loadError = error
        }
    }

    private func save() async {
        guard let d = draft, let api = session.api else { return }
        busy = true
        defer { busy = false }
        let fields: [String: FormValue] = [
            "staleAfterHours": .one(String(d.staleAfterHours)),
            "reapprovalThresholdPct": .one(String(d.reapprovalThresholdPct)),
            "maxSealDays": .one(String(d.maxSealDays)),
            "budgetAlertPct": .one(String(d.budgetAlertPct)),
            "budgetAlertCooldownHours": .one(String(d.budgetAlertCooldownHours)),
            "recentDeleteHours": .one(String(d.recentDeleteHours)),
            "maxNudges": .one(String(d.maxNudges)),
            "inviteTtlDays": .one(String(d.inviteTtlDays)),
            "recurringCatchupMax": .one(String(d.recurringCatchupMax)),
            "weekStartDay": .one(String(d.weekStartDay))
        ]
        do {
            try await api.page("admin/advanced", "save", fields: fields)
            errorText = nil
            saved += 1
            await load()
            await session.refreshMe()
        } catch {
            session.handle(error)
            errorText = error.localizedDescription
        }
    }
}

nonisolated struct AdvancedPage: Decodable, Sendable, Equatable {
    struct WeekDay: Decodable, Sendable, Equatable {
        let value: Int
        let label: String
    }
    let isOwner: Bool
    var staleAfterHours: Int
    var reapprovalThresholdPct: Int
    var maxSealDays: Int
    var budgetAlertPct: Int
    var budgetAlertCooldownHours: Int
    var recentDeleteHours: Int
    var maxNudges: Int
    var inviteTtlDays: Int
    var recurringCatchupMax: Int
    var bucketChargesSkipApproval: Bool
    var settleUpEnabled: Bool
    var weekStartDay: Int
    let weekDays: [WeekDay]
}
