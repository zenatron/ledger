import SwiftUI

/// A slice of the ledger — one category, one person, one place, one day —
/// reached from Activity, the map, or a hold menu. The server filters with the
/// web ledger's own parser, so the rows add up to the figure that was tapped.
struct FilteredLedgerScreen: View {
    let filter: LedgerFilter
    let me: Me
    var onShow: (LedgerFilter) -> Void = { _ in }

    @Environment(Session.self) private var session
    @State private var entries: [LedgerEntry] = []
    @State private var total = 0
    @State private var hasMore = false
    @State private var loaded = false
    @State private var errorText: String?

    var body: some View {
        List {
            Section {
                ForEach(entries) { entry in
                    Group {
                        switch entry {
                        case .purchase(let item):
                            NavigationLink(value: item) {
                                PurchaseRow(item: item, staleAfterHours: me.workspace.staleAfterHours, waiting: false)
                            }
                            .navigationLinkIndicatorVisibility(.hidden)
                            .purchaseContextMenu(item, me: me, actions: .init(show: onShow))
                        case .movement(let m):
                            MovementRow(movement: m)
                        }
                    }
                    .ledgerRowStyle()
                    .onAppear { if entry.id == entries.last?.id { Task { await load(more: true) } } }
                }
            } header: {
                HStack {
                    Overline(text: filter.subtitle ?? "Purchases")
                    Spacer()
                    if loaded {
                        Text(hasMore ? "\(total) items" : "\(total) \(total == 1 ? "item" : "items") · \(Format.money(sum, me.workspace.currency))")
                            .font(Typeface.body(14))
                            .foregroundStyle(Palette.ink3)
                            .monospacedDigit()
                    }
                }
            }
            if loaded && entries.isEmpty {
                Text(errorText ?? "Nothing here.")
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
        .paperBackground()
        .navigationTitle(filter.title)
        .navigationBarTitleDisplayMode(.large)
        .task { if !loaded { await load(more: false) } }
        .refreshable { await load(more: false) }
    }

    /// Sum of what's loaded so far — the whole slice once paging finishes.
    private var sum: Int {
        entries.reduce(0) { acc, e in
            if case .purchase(let p) = e { return acc + (p.isRefund ? -p.amountMinor : p.amountMinor) }
            return acc
        }
    }

    private func load(more: Bool) async {
        guard let api = session.api, !more || hasMore else { return }
        var q = filter.items
        q.append(.init(name: "offset", value: "\(more ? entries.count : 0)"))
        q.append(.init(name: "limit", value: "100"))
        do {
            let page: LedgerPage = try await api.get("ledger", query: q)
            entries = more ? entries + page.entries.filter { e in !entries.contains { $0.id == e.id } } : page.entries
            total = page.total
            hasMore = page.hasMore
            errorText = nil
        } catch {
            session.handle(error)
            errorText = error.localizedDescription
        }
        loaded = true
    }
}
