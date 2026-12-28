import SwiftUI

struct LedgerScreen: View {
    let me: Me
    @Environment(Session.self) private var session
    @Environment(\.ledgerAccent) private var accent
    @State private var model = LedgerModel()
    @State private var showSettings = false
    @State private var denying: PurchaseItem?
    @State private var denyReason = ""
    @State private var decided = 0
    /// Requests just answered from the list, wearing their stamp before they leave.
    @State private var stamped: [String: Verdict] = [:]
    @State private var path = NavigationPath()
    @State private var composing = false
    @State private var describe: String?

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if model.search.isEmpty && model.tokens.isEmpty {
                    SafeToSpendCard(sts: model.safeToSpend)
                        .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 12, trailing: 16))
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                }

                if let error = model.errorText, model.entries.isEmpty {
                    Text(error)
                        .font(Typeface.body(15))
                        .foregroundStyle(Palette.deny)
                        .listRowBackground(Color.clear)
                }

                if let s = model.sections {
                    section("Needs your decision", s.toDecide, tint: Palette.pending, decidable: true)
                    section("Waiting on someone else", s.yourRequests, tint: Palette.pending)
                    section("Confirm what you paid", s.toConfirm, tint: accent)
                    section("Sleeping on it", s.sleeping, tint: Palette.seal)
                }

                // Recent, cut into the household's days, as the web reads it: a dated
                // rule, that day's spending against it, then the day's rows.
                ForEach(LedgerDay.group(model.entries, timeZone: me.workspace.timeZone)) { day in
                    Section {
                        ForEach(day.entries) { entry in
                            row(for: entry)
                                .onAppear {
                                    if entry.id == model.entries.last?.id {
                                        Task { if let api = session.api { await model.loadMore(api) } }
                                    }
                                }
                        }
                    } header: {
                        HStack(alignment: .firstTextBaseline) {
                            Overline(text: day.label)
                            Spacer()
                            if day.spentMinor != 0 {
                                Text(Format.money(day.spentMinor, me.workspace.currency))
                                    .font(Typeface.body(14))
                                    .monospacedDigit()
                                    .foregroundStyle(Palette.ink3)
                            }
                        }
                    }
                }
                if model.loadingMore {
                    ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear).listRowSeparator(.hidden)
                }

                if model.loaded && model.entries.isEmpty && model.errorText == nil {
                    let blank = model.search.isEmpty && model.tokens.isEmpty
                    VStack(spacing: 4) {
                        HarmonyBird(mood: blank ? .asleep : .thinking).frame(width: 150, height: 150)
                        Text(blank ? "Nothing in the ledger yet." : "Nothing matches that.")
                            .font(Typeface.body(16))
                            .foregroundStyle(Palette.ink3)
                        if blank {
                            Text("Tap + to log what you buy, or to ask first.")
                                .font(Typeface.body(14))
                                .foregroundStyle(Palette.ink3)
                                .multilineTextAlignment(.center)
                        }
                    }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 20)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .listSectionSpacing(20)
            .environment(\.defaultMinListRowHeight, 0)
            .paperBackground()
            .navigationTitle("Ledger")
            .navigationSubtitle(model.loaded
                ? "\(me.workspace.name) · \(model.total) \(model.total == 1 ? "item" : "items")"
                : me.workspace.name)
            .searchable(text: $model.search, editableTokens: $model.tokens,
                        placement: .navigationBarDrawer(displayMode: .always), prompt: "Search the ledger…") { $token in
                Label(token.label, systemImage: token.symbol)
            }
            .searchSuggestions {
                ForEach(suggestedTokens) { t in
                    Label(t.label, systemImage: t.symbol)
                        .searchCompletion(t)
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    WorkspaceMark(name: me.workspace.name, accent: accent, size: 30)
                }
                .sharedBackgroundVisibility(.hidden)
                ToolbarItem(placement: .topBarTrailing) { HarmonyButton() }
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
                ToolbarItem(placement: .topBarTrailing) {
                    Button { describe = nil; composing = true } label: {
                        Image(systemName: "plus")
                    }
                    .buttonStyle(.glassProminent)
                    .accessibilityLabel("New purchase")
                }
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showSettings = true } label: {
                        Image(systemName: "gearshape")
                    }
                    .accessibilityLabel("Settings")
                }
            }
            .navigationDestination(for: PurchaseItem.self) { item in
                PurchaseDetailScreen(id: item.id, initial: item, me: me) { model.removeFromQueue(item.id) }
            }
            .navigationDestination(for: LedgerFilter.self) { f in
                FilteredLedgerScreen(filter: f, me: me) { path.append($0) }
            }
            .navigationDestination(for: PurchaseRef.self) { ref in
                PurchaseDetailScreen(id: ref.id, me: me) { model.removeFromQueue(ref.id) }
            }
            .sheet(isPresented: $composing) {
                NewPurchaseSheet(me: me, describe: describe) { _ in
                    Task { if let api = session.api { await model.load(api, session: session) } }
                }
            }
            .onChange(of: Push.shared.pendingPurchaseId, initial: true) { _, id in
                guard let id else { return }
                Push.shared.pendingPurchaseId = nil
                composing = false
                path = NavigationPath([PurchaseRef(id: id)])
            }
            .onChange(of: AppRoutes.shared.describe) { _, text in
                guard let text else { return }
                AppRoutes.shared.describe = nil
                path = NavigationPath()
                describe = text
                composing = true
            }
            .onChange(of: Push.shared.pendingCompose, initial: true) { _, go in
                guard go else { return }
                Push.shared.pendingCompose = false
                path = NavigationPath()
                composing = true
            }
            .onChange(of: Push.shared.arrivals) {
                Task { if let api = session.api { await model.load(api, session: session) } }
            }
            .onChange(of: Connectivity.shared.reconnects) {
                Task { if let api = session.api { await model.load(api, session: session) } }
            }
            .onChange(of: model.tokens) { _, tokens in
                // One of each kind: a newer category replaces the older one.
                var seen = Set<LedgerToken.Kind>()
                let kept = tokens.reversed().filter { seen.insert($0.kind).inserted }.reversed()
                if kept.count != tokens.count { model.tokens = Array(kept) }
            }
            .task(id: model.queryKey) {
                // Debounce typing; the first load runs at once.
                if model.loaded { try? await Task.sleep(for: .milliseconds(250)) }
                guard !Task.isCancelled, let api = session.api else { return }
                await model.load(api, session: session)
            }
            .refreshable {
                if let api = session.api { await model.load(api, session: session) }
            }
            .sheet(isPresented: $showSettings) { SettingsSheet(me: me) }
            .alert("Deny this request?", isPresented: Binding(
                get: { denying != nil }, set: { if !$0 { denying = nil } }
            ), presenting: denying) { item in
                TextField("Reason (optional)", text: $denyReason)
                Button("Deny", role: .destructive) { Task { await deny(item) } }
                Button("Cancel", role: .cancel) {}
            } message: { item in
                Text("\(item.itemName) · \(Format.money(item.amountMinor, item.currency)) from \(item.requester.name)")
            }
            .sensoryFeedback(.success, trigger: decided)
        }
    }

    /// What the typed text could mean as a filter: a category, a person, recurring.
    private var suggestedTokens: [LedgerToken] {
        let q = model.search.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return [] }
        var out: [LedgerToken] = me.categories
            .filter { $0.name.lowercased().contains(q) }
            .map { LedgerToken(kind: .category, value: $0.id, label: [$0.icon, $0.name].compactMap { $0 }.joined(separator: " "), symbol: "tag") }
        out += me.members
            .filter { $0.name.lowercased().contains(q) }
            .map { LedgerToken(kind: .member, value: $0.id, label: $0.name, symbol: "person") }
        if "recurring".hasPrefix(q) || "repeat".hasPrefix(q) {
            out.append(LedgerToken(kind: .recurring, value: "1", label: "Recurring", symbol: "repeat"))
        }
        return out.filter { t in !model.tokens.contains(t) }
    }

    @ViewBuilder
    private func section(_ title: String, _ items: [PurchaseItem], tint: Color, decidable: Bool = false) -> some View {
        if !items.isEmpty {
            Section {
                ForEach(items) { item in
                    NavigationLink(value: item) {
                        if decidable {
                            DecisionSlip(item: item, staleAfterHours: me.workspace.staleAfterHours, verdict: stamped[item.id])
                        } else {
                            PurchaseRow(item: item, staleAfterHours: me.workspace.staleAfterHours, place: .todo)
                        }
                    }
                    .navigationLinkIndicatorVisibility(.hidden)
                    .purchaseContextMenu(item, me: me, actions: menuActions)
                    .modifier(TodoRowStyle(slip: decidable))
                    .swipeActions(edge: .leading, allowsFullSwipe: true) {
                        if decidable && item.canDecide && me.canApprove {
                            Button { Task { await approve(item) } } label: {
                                Label("Approve", systemImage: "checkmark")
                            }
                            .tint(Palette.approve)
                        }
                    }
                    .swipeActions(edge: .trailing) {
                        if decidable && item.canDecide && me.canApprove {
                            Button { denyReason = ""; denying = item } label: {
                                Label("Deny", systemImage: "xmark")
                            }
                            .tint(Palette.deny)
                        }
                    }
                }
            } header: {
                HStack {
                    Overline(text: title, color: tint)
                    Spacer()
                    Text("\(items.count)")
                        .font(Typeface.body(13, .semibold))
                        .monospacedDigit()
                        .foregroundStyle(tint)
                        .frame(minWidth: 26, minHeight: 26)
                        .background(Circle().fill(tint.opacity(0.14)))
                }
            }
        }
    }

    @ViewBuilder
    private func row(for entry: LedgerEntry) -> some View {
        switch entry {
        case .purchase(let item):
            NavigationLink(value: item) {
                PurchaseRow(item: item, staleAfterHours: me.workspace.staleAfterHours, place: .day)
            }
            .navigationLinkIndicatorVisibility(.hidden)
            .purchaseContextMenu(item, me: me, actions: menuActions)
            .ledgerRowStyle()
        case .movement(let m):
            MovementRow(movement: m, place: .day).ledgerRowStyle()
        }
    }

    private var menuActions: PurchaseMenuActions {
        PurchaseMenuActions(
            approve: { item in Task { await approve(item) } },
            deny: { item in denyReason = ""; denying = item },
            show: { filter in path.append(filter) })
    }

    /// The mark lands on the slip, is seen, and the slip leaves the desk.
    private func stamp(_ id: String, _ verdict: Verdict) async {
        withAnimation(.easeIn(duration: 0.18)) { stamped[id] = verdict }
        try? await Task.sleep(for: .milliseconds(750))
        withAnimation { model.removeFromQueue(id) }
        stamped[id] = nil
    }

    private func approve(_ item: PurchaseItem) async {
        guard let api = session.api else { return }
        do {
            let _: Decision = try await api.post("purchases/\(item.id)/approve")
            await stamp(item.id, .approved)
            decided += 1
            await model.load(api, session: session)
        } catch {
            Haptics.error()
            session.handle(error)
            model.errorText = error.localizedDescription
        }
    }

    private func deny(_ item: PurchaseItem) async {
        guard let api = session.api else { return }
        do {
            let reason = denyReason.trimmingCharacters(in: .whitespaces)
            let _: Decision = try await api.post(
                "purchases/\(item.id)/deny", body: reason.isEmpty ? [:] : ["reason": reason])
            Haptics.warning()
            await stamp(item.id, .denied)
            await model.load(api, session: session)
        } catch {
            Haptics.error()
            session.handle(error)
            model.errorText = error.localizedDescription
        }
    }
}

/// A purchase known only by id — opened from a notification.
struct PurchaseRef: Hashable {
    let id: String
}

nonisolated struct Decision: Decodable, Sendable {
    let id: String
    let state: PurchaseState
}

extension View {
    func ledgerRowStyle() -> some View {
        self
            .listRowBackground(Color.clear)
            .listRowSeparatorTint(Palette.hairline)
            .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
            .alignmentGuide(.listRowSeparatorLeading) { _ in 60 }
    }
}

/// One of the household's days in the Recent list.
struct LedgerDay: Identifiable {
    /// YYYY-MM-DD in the workspace's zone.
    let id: String
    let label: String
    /// Money that settled that day: completed purchases less refunds. Movements
    /// and requests don't count — the same basis as the web and the analytics.
    var spentMinor: Int
    var entries: [LedgerEntry]

    /// Rows arrive newest first, so a day's rows are contiguous.
    static func group(_ entries: [LedgerEntry], timeZone: TimeZone, now: Date = .now) -> [LedgerDay] {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let today = cal.startOfDay(for: now)
        let yesterday = cal.date(byAdding: .day, value: -1, to: today) ?? today
        let thisYear = cal.component(.year, from: now)
        var days: [LedgerDay] = []
        for entry in entries {
            let at: Date
            var spent = 0
            switch entry {
            case .purchase(let p):
                at = p.at
                if p.state == .completed || p.state == .refunded { spent = p.amountMinor }
            case .movement(let m):
                at = m.at
            }
            let c = cal.dateComponents([.year, .month, .day], from: at)
            let key = String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
            if days.last?.id != key {
                let start = cal.startOfDay(for: at)
                let label: String
                if start == today { label = "Today" }
                else if start == yesterday { label = "Yesterday" }
                else {
                    var style = Date.FormatStyle.dateTime.weekday(.abbreviated).month(.abbreviated).day()
                    if c.year != thisYear { style = style.year() }
                    style.timeZone = timeZone
                    label = at.formatted(style)
                }
                days.append(LedgerDay(id: key, label: label, spentMinor: 0, entries: []))
            }
            days[days.count - 1].entries.append(entry)
            days[days.count - 1].spentMinor += spent
        }
        return days
    }
}
