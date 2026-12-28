import Foundation
import Observation
import WidgetKit

/// The ledger screen's data: the to-do sections, the Recent feed (paged), and
/// Safe to Spend. Approve and deny update the list optimistically.
@Observable
final class LedgerModel {
    private(set) var sections: LedgerPage.Sections?
    private(set) var entries: [LedgerEntry] = []
    private(set) var total = 0
    private(set) var hasMore = false
    private(set) var safeToSpend: SafeToSpend?
    private(set) var loaded = false
    private(set) var loadingMore = false
    var errorText: String?
    var search = ""
    /// Search tokens: one category, one person, or recurring only — the
    /// ledger's own filter params, picked as iOS picks them (Mail, Photos).
    var tokens: [LedgerToken] = []

    /// What a load depends on, so typing and token changes both reload.
    var queryKey: String { search + "|" + tokens.map(\.id).joined(separator: ",") }

    private let pageSize = 50

    /// `settled` runs between the answer arriving and the page changing.
    func load(_ api: APIClient, session: Session, settled: () async -> Void = {}) async {
        let query = search.trimmingCharacters(in: .whitespaces)
        let filters = tokenItems
        do {
            async let page: LedgerPage = api.get("ledger", query: Self.query(query, offset: 0, limit: pageSize) + filters)
            async let sts: SafeToSpend = api.get("safe-to-spend")
            let (p, s) = try await (page, sts)
            await settled()
            // A slower, older search must not overwrite a newer one.
            guard query == search.trimmingCharacters(in: .whitespaces), filters == tokenItems else { return }
            sections = p.sections
            if let s = p.sections { Push.shared.setAwaiting(s.toDecide.count) }
            entries = p.entries
            total = p.total
            hasMore = p.hasMore
            safeToSpend = s
            if let me = session.me { Self.shareWithWidget(s, me: me) }
            errorText = nil
        } catch is CancellationError {
            return
        } catch {
            session.handle(error)
            errorText = error.localizedDescription
        }
        loaded = true
    }

    /// Hand the widget the figure just shown, and ask it to redraw only when
    /// it changed (WidgetKit rations reloads).
    private static func shareWithWidget(_ s: SafeToSpend, me: Me) {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let end = cal.date(from: s.horizon.toExclusive.dateComponents).flatMap { cal.date(byAdding: .day, value: -1, to: $0) }
        let through = end.map { d -> String in
            let p = cal.dateComponents([.year, .month, .day], from: d)
            return String(format: "%04d-%02d-%02d", p.year!, p.month!, p.day!)
        } ?? ""
        let snapshot = WidgetBridge.Snapshot(
            workspaceName: me.workspace.name, accent: me.workspace.accent, currency: s.currency,
            freeMinor: s.freeMinor, status: s.status.rawValue, summary: s.summary, through: through, savedAt: .now)
        let before = WidgetBridge.load()
        WidgetBridge.save(snapshot)
        let changed = before.map {
            $0.freeMinor != snapshot.freeMinor || $0.status != snapshot.status || $0.summary != snapshot.summary
                || $0.through != snapshot.through || $0.workspaceName != snapshot.workspaceName
        } ?? true
        if changed { WidgetCenter.shared.reloadTimelines(ofKind: WidgetBridge.kind) }
    }

    func loadMore(_ api: APIClient) async {
        guard hasMore, !loadingMore else { return }
        loadingMore = true
        defer { loadingMore = false }
        let query = search.trimmingCharacters(in: .whitespaces)
        if let p: LedgerPage = try? await api.get(
            "ledger", query: Self.query(query, offset: entries.count, limit: pageSize) + tokenItems)
        {
            let seen = Set(entries.map(\.id))
            entries += p.entries.filter { !seen.contains($0.id) }
            hasMore = p.hasMore
        }
    }

    /// Take a decided request out of "Awaiting your decision" right away.
    func removeFromQueue(_ id: String) {
        guard let s = sections else { return }
        Push.shared.setAwaiting(s.toDecide.filter { $0.id != id }.count)
        sections = .init(
            toDecide: s.toDecide.filter { $0.id != id },
            yourRequests: s.yourRequests,
            toConfirm: s.toConfirm,
            sleeping: s.sleeping)
    }

    /// Tokens as the web ledger's own params; a later token of a kind replaces an earlier one.
    private var tokenItems: [URLQueryItem] {
        var byKind: [LedgerToken.Kind: LedgerToken] = [:]
        for t in tokens { byKind[t.kind] = t }
        return byKind.values.sorted { $0.id < $1.id }.map { t in
            switch t.kind {
            case .category: URLQueryItem(name: "category", value: t.value)
            case .member: URLQueryItem(name: "member", value: t.value)
            case .recurring: URLQueryItem(name: "recurring", value: "1")
            }
        }
    }

    private static func query(_ q: String, offset: Int, limit: Int) -> [URLQueryItem] {
        var items = [URLQueryItem(name: "offset", value: "\(offset)"), .init(name: "limit", value: "\(limit)")]
        if !q.isEmpty { items.append(.init(name: "q", value: q)) }
        return items
    }
}

/// A filter in the search field.
struct LedgerToken: Identifiable, Hashable {
    enum Kind: Hashable { case category, member, recurring }
    let kind: Kind
    let value: String
    let label: String
    let symbol: String
    var id: String { "\(kind)-\(value)" }
}
