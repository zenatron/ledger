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
    @State private var path = NavigationPath()
    @State private var composing = false
    @State private var describe: String?

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if model.search.isEmpty {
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
                    section("Awaiting your decision", s.toDecide, tint: Palette.pending, decidable: true)
                    section("Waiting on someone else", s.yourRequests, tint: Palette.pending)
                    section("Confirm what you paid", s.toConfirm, tint: accent)
                    section("Sleeping on it", s.sleeping, tint: Palette.seal)
                }

                Section {
                    ForEach(model.entries) { entry in
                        row(for: entry)
                            .onAppear {
                                if entry.id == model.entries.last?.id {
                                    Task { if let api = session.api { await model.loadMore(api) } }
                                }
                            }
                    }
                    if model.loadingMore {
                        ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear)
                    }
                } header: {
                    HStack {
                        Overline(text: model.search.isEmpty ? "Recent" : "Results")
                        Spacer()
                        if model.loaded {
                            Text("\(model.total) \(model.total == 1 ? "item" : "items")")
                                .font(Typeface.body(14))
                                .foregroundStyle(Palette.ink3)
                        }
                    }
                }

                if model.loaded && model.entries.isEmpty && model.errorText == nil {
                    Text(model.search.isEmpty ? "Nothing in the ledger yet." : "Nothing matches that.")
                        .font(Typeface.body(16))
                        .foregroundStyle(Palette.ink3)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 32)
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
            .navigationSubtitle(me.workspace.name)
            .searchable(text: $model.search, prompt: "Search the ledger")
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
            .task(id: model.search) {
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

    @ViewBuilder
    private func section(_ title: String, _ items: [PurchaseItem], tint: Color, decidable: Bool = false) -> some View {
        if !items.isEmpty {
            Section {
                ForEach(items) { item in
                    NavigationLink(value: item) {
                        PurchaseRow(item: item, staleAfterHours: me.workspace.staleAfterHours, waiting: true)
                    }
                    .navigationLinkIndicatorVisibility(.hidden)
                    .purchaseContextMenu(item, me: me, actions: menuActions)
                    .ledgerRowStyle()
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
                Overline(text: "\(title) · \(items.count)", color: tint)
            }
        }
    }

    @ViewBuilder
    private func row(for entry: LedgerEntry) -> some View {
        switch entry {
        case .purchase(let item):
            NavigationLink(value: item) {
                PurchaseRow(item: item, staleAfterHours: me.workspace.staleAfterHours, waiting: false)
            }
            .navigationLinkIndicatorVisibility(.hidden)
            .purchaseContextMenu(item, me: me, actions: menuActions)
            .ledgerRowStyle()
        case .movement(let m):
            MovementRow(movement: m).ledgerRowStyle()
        }
    }

    private var menuActions: PurchaseMenuActions {
        PurchaseMenuActions(
            approve: { item in Task { await approve(item) } },
            deny: { item in denyReason = ""; denying = item },
            show: { filter in path.append(filter) })
    }

    private func approve(_ item: PurchaseItem) async {
        guard let api = session.api else { return }
        do {
            let _: Decision = try await api.post("purchases/\(item.id)/approve")
            model.removeFromQueue(item.id)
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
            model.removeFromQueue(item.id)
            Haptics.warning()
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
