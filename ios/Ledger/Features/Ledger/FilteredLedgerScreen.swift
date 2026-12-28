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
            // The rows added up, on a slip torn off above them.
            if loaded && !entries.isEmpty {
                totalSlip
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 12, trailing: 16))
            }
            Section {
                ForEach(entries) { entry in
                    Group {
                        switch entry {
                        case .purchase(let item):
                            NavigationLink(value: item) {
                                PurchaseRow(item: item, staleAfterHours: me.workspace.staleAfterHours, place: .list)
                            }
                            .navigationLinkIndicatorVisibility(.hidden)
                            .purchaseContextMenu(item, me: me, actions: .init(show: onShow))
                        case .movement(let m):
                            MovementRow(movement: m, place: .list)
                        }
                    }
                    .ledgerRowStyle()
                    .onAppear { if entry.id == entries.last?.id { Task { await load(more: true) } } }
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
        .pullToRefresh { _ in await load(more: false) }
    }

    private var totalSlip: some View {
        let items = "\(total) \(total == 1 ? "item" : "items")"
        return VStack(spacing: 6) {
            Overline(text: filter.subtitle ?? "Purchases")
            // Only a whole slice has a sum; until then, just how long it is.
            if !hasMore {
                SplitFigure(minor: sum, currency: me.workspace.currency)
            }
            Text(hasMore ? items : "spent · \(items)")
                .font(Typeface.body(14))
                .monospacedDigit()
                .foregroundStyle(Palette.ink3)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .padding(.bottom, 24)
        .background(SlipShape(tooth: 7).fill(Palette.surface).shadow(color: .black.opacity(0.12), radius: 8, y: 4))
        .accessibilityElement(children: .combine)
    }

    /// Money that settled, as the ledger's day totals count it: a request or a
    /// denial is listed but isn't spent.
    private var sum: Int {
        entries.reduce(0) { acc, e in
            if case .purchase(let p) = e, p.state == .completed || p.state == .refunded { return acc + p.amountMinor }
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
