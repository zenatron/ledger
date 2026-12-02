import Foundation
import Observation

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

    private let pageSize = 50

    func load(_ api: APIClient, session: Session) async {
        let query = search.trimmingCharacters(in: .whitespaces)
        do {
            async let page: LedgerPage = api.get("ledger", query: Self.query(query, offset: 0, limit: pageSize))
            async let sts: SafeToSpend = api.get("safe-to-spend")
            let (p, s) = try await (page, sts)
            // A slower, older search must not overwrite a newer one.
            guard query == search.trimmingCharacters(in: .whitespaces) else { return }
            sections = p.sections
            if let s = p.sections { Push.shared.setAwaiting(s.toDecide.count) }
            entries = p.entries
            total = p.total
            hasMore = p.hasMore
            safeToSpend = s
            errorText = nil
        } catch is CancellationError {
            return
        } catch {
            session.handle(error)
            errorText = error.localizedDescription
        }
        loaded = true
    }

    func loadMore(_ api: APIClient) async {
        guard hasMore, !loadingMore else { return }
        loadingMore = true
        defer { loadingMore = false }
        let query = search.trimmingCharacters(in: .whitespaces)
        if let p: LedgerPage = try? await api.get(
            "ledger", query: Self.query(query, offset: entries.count, limit: pageSize))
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

    private static func query(_ q: String, offset: Int, limit: Int) -> [URLQueryItem] {
        var items = [URLQueryItem(name: "offset", value: "\(offset)"), .init(name: "limit", value: "\(limit)")]
        if !q.isEmpty { items.append(.init(name: "q", value: q)) }
        return items
    }
}
