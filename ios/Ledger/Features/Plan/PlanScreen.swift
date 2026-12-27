import SwiftUI

/// Money already spoken for before anything discretionary, on one page: the
/// pad says when, the buckets how far along, the charges what each one costs.
struct PlanScreen: View {
    let me: Me

    @Environment(Session.self) private var session
    @State private var page: PlanPage?
    @State private var errorText: String?
    @State private var path = NavigationPath()
    @State private var ending: RecurringRule?
    /// Goes up with any change here, so the pad follows; `saves` only when the person made one.
    @State private var changed = 0
    @State private var saves = 0
    @State private var sheet: PlanSheet?
    @State private var archiving: Bucket?

    private enum PlanSheet: Identifiable {
        case newRule, editRule(RecurringRule), restartRule(RecurringRule)
        case newBucket, editBucket(Bucket), moveMoney(Bucket)
        case newAllowance, changeAllowance(Bucket)
        var id: String {
            switch self {
            case .newRule: "newRule"
            case .editRule(let r): "edit\(r.id)"
            case .restartRule(let r): "restart\(r.id)"
            case .newBucket: "newBucket"
            case .editBucket(let b): "editBucket\(b.id)"
            case .moveMoney(let b): "move\(b.id)"
            case .newAllowance: "newAllowance"
            case .changeAllowance(let b): "allowance\(b.id)"
            }
        }
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollViewReader { scroller in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        CalendarPad(plan: page, refresh: changed).padding(.top, 8)
                        if let page {
                            shelf(page.buckets).padding(.top, 44).id("buckets")
                            charges(page.recurring).padding(.top, 44).id("charges")
                        } else if let errorText {
                            Text(errorText)
                                .font(Typeface.body(16))
                                .foregroundStyle(Palette.ink3)
                                .padding(.top, 40)
                        } else {
                            ProgressView().frame(maxWidth: .infinity).padding(.top, 80)
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 32)
                }
                .scrollEdgeEffectStyle(.soft, for: .top)
                .paperBackground()
                #if DEBUG
                // `-LedgerPlan buckets` or `-LedgerPlan charges` opens there.
                .onChange(of: page == nil) { _, missing in
                    guard !missing, let part = UserDefaults.standard.string(forKey: "LedgerPlan") else { return }
                    Task {
                        try? await Task.sleep(for: .seconds(1))
                        scroller.scrollTo(part, anchor: .top)
                    }
                }
                #endif
            }
            .navigationTitle("Plan")
            .navigationSubtitle(me.workspace.name)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { HarmonyButton() }
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button { sheet = .newRule } label: { Label("Recurring Charge", systemImage: "repeat") }
                        Button { sheet = .newBucket } label: { Label("Bucket", systemImage: "wallet.bifold") }
                        if let b = page?.buckets, b.isOwner, !b.withoutAllowance.isEmpty {
                            Button { sheet = .newAllowance } label: { Label("Allowance", systemImage: "person.badge.plus") }
                        }
                    } label: { Image(systemName: "plus") }
                    .menuStyle(.button)
                    .buttonStyle(.glassProminent)
                    .disabled(page == nil)
                    .accessibilityLabel("Add to plan")
                }
            }
            .sheet(item: $sheet) { s in
                if let page {
                    switch s {
                    case .newRule: RecurringSheet(me: me, plan: page.recurring, mode: .create, onSaved: saved)
                    case .editRule(let r): RecurringSheet(me: me, plan: page.recurring, mode: .edit(r), onSaved: saved)
                    case .restartRule(let r): RecurringSheet(me: me, plan: page.recurring, mode: .restart(r), onSaved: saved)
                    case .newBucket: BucketSheet(me: me, plan: page.buckets, editing: nil, onSaved: saved)
                    case .editBucket(let b): BucketSheet(me: me, plan: page.buckets, editing: b, onSaved: saved)
                    case .newAllowance: AllowanceSheet(me: me, plan: page.buckets, existing: nil, onSaved: saved)
                    case .changeAllowance(let b): AllowanceSheet(me: me, plan: page.buckets, existing: b, onSaved: saved)
                    case .moveMoney(let b): MoveMoneySheet(me: me, bucket: b, onSaved: saved)
                    }
                }
            }
            .refreshable {
                changed += 1
                await load()
            }
            .task { await load() }
            #if DEBUG
            // `-LedgerSheet newRule|editRule|newBucket` opens a form once the page is in.
            .onChange(of: page == nil) { _, missing in
                guard !missing, sheet == nil, let page else { return }
                switch UserDefaults.standard.string(forKey: "LedgerSheet") {
                case "newRule": sheet = .newRule
                case "newBucket": sheet = .newBucket
                case "editRule": if let r = page.recurring.rules.first(where: \.mine) { sheet = .editRule(r) }
                case "newAllowance": sheet = .newAllowance
                default: break
                }
            }
            #endif
            .onChange(of: Push.shared.arrivals) {
                changed += 1
                Task { await load() }
            }
            .onChange(of: Connectivity.shared.reconnects) { Task { await load() } }
            .sensoryFeedback(.success, trigger: saves)
            .navigationDestination(for: LedgerFilter.self) { f in
                FilteredLedgerScreen(filter: f, me: me) { path.append($0) }
            }
            .navigationDestination(for: PurchaseItem.self) { item in
                PurchaseDetailScreen(id: item.id, initial: item, me: me)
            }
            .archiveBucketDialog($archiving, plan: page?.buckets ?? .empty) { b, to in
                await archive(b, into: to)
            }
            .confirmationDialog(
                "End \(ending?.itemName ?? "this charge")?",
                isPresented: Binding(get: { ending != nil }, set: { if !$0 { ending = nil } }),
                titleVisibility: .visible, presenting: ending
            ) { rule in
                Button("End it", role: .destructive) { Task { await act("end", rule) } }
            } message: { _ in
                Text("No more charges are made. What it already cost stays in the ledger, and you can start it again later.")
            }
        }
    }

    private func charges(_ r: RecurringPlan) -> some View {
        ChargeList(plan: r, onAdd: { sheet = .newRule }, onEdit: { sheet = .editRule($0) }, onRestart: { sheet = .restartRule($0) },
                   onAct: { action, rule in Task { await act(action, rule) } }, onEnd: { ending = $0 },
                   onShow: { path.append($0) })
    }

    private func shelf(_ b: BucketsPlan) -> some View {
        BucketShelf(plan: b, onAdd: { sheet = .newBucket }, onEdit: { sheet = .editBucket($0) },
                    onAllowance: { sheet = .changeAllowance($0) }, onMove: { sheet = .moveMoney($0) },
                    onAct: { action, b in Task { await bucketAct(action, b) } }, onArchive: { archiving = $0 },
                    onRestore: { a in Task { await restore(a) } })
    }

    private func restore(_ a: BucketsPlan.ArchivedBucket) async {
        guard let api = session.api else { return }
        do {
            try await api.act("buckets", "restore", ["bucketId": a.id])
            Haptics.success()
            changed += 1
            await load()
        } catch {
            Haptics.error()
            session.handle(error)
            errorText = error.localizedDescription
        }
    }

    // MARK: data

    private func load() async {
        guard let api = session.api else { return }
        do {
            let next: PlanPage = try await api.get("plan")
            withAnimation(.easeOut(duration: 0.2)) { page = next }
            errorText = nil
        } catch is CancellationError {
        } catch {
            session.handle(error)
            errorText = error.localizedDescription
        }
    }

    private func saved() {
        saves += 1
        changed += 1
        Task { await load() }
    }

    private func archive(_ b: Bucket, into to: Bucket?) async {
        guard let api = session.api else { return }
        do {
            var fields = ["bucketId": b.id]
            if let to { fields["transferTo"] = to.id }
            try await api.act("buckets", "archive", fields)
            Haptics.warning()
            changed += 1
            await load()
        } catch {
            Haptics.error()
            session.handle(error)
            errorText = error.localizedDescription
        }
    }

    private func bucketAct(_ action: String, _ b: Bucket) async {
        guard let api = session.api else { return }
        do {
            try await api.act("buckets", action, ["bucketId": b.id])
            saves += 1
            changed += 1
            await load()
        } catch {
            Haptics.error()
            session.handle(error)
            errorText = error.localizedDescription
        }
    }

    private func act(_ action: String, _ rule: RecurringRule) async {
        guard let api = session.api else { return }
        do {
            try await api.act("plan", action, ["ruleId": rule.id])
            saves += 1
            changed += 1
            await load()
        } catch {
            Haptics.error()
            session.handle(error)
            errorText = error.localizedDescription
        }
    }
}

/// A page with nothing on it yet says what would go there.
struct EmptyCard: View {
    /// One of the rendered desk objects (`scripts/render/objects.py`).
    let art: String
    let title: String
    let text: String
    /// The one thing to do about it, as the empty states in Apple's own apps offer.
    var action: (String, () -> Void)? = nil

    var body: some View {
        VStack(spacing: 10) {
            Image(art)
                .resizable()
                .scaledToFit()
                .frame(width: 168, height: 168)
                .padding(.top, -16)
                .padding(.bottom, -14)
                .accessibilityHidden(true)
            Text(title).font(Typeface.body(18, .semibold)).foregroundStyle(Palette.ink)
            Text(text)
                .font(Typeface.body(15))
                .foregroundStyle(Palette.ink3)
                .multilineTextAlignment(.center)
            if let action {
                Button(action.0, action: action.1)
                    .buttonStyle(.glassProminent)
                    .font(Typeface.body(16, .semibold))
                    .padding(.top, 10)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 40)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(Palette.surface)
                .shadow(color: Palette.ink.opacity(0.05), radius: 10, y: 4)
        )
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Palette.hairline))
    }
}

extension APIClient {
    /// Run one of a web page's form actions through the API.
    func act(_ path: String, _ action: String, _ fields: [String: String]) async throws {
        try await act(path, action, fields: fields.mapValues { .one($0) })
    }

    func act(_ path: String, _ action: String, fields: [String: FormValue]) async throws {
        let _: ActionOK = try await post(path, json: FormAction(action: action, fields: fields))
    }
}
