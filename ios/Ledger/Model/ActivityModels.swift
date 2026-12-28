import Foundation

// Wire types for /api/v1/activity and /api/v1/places.

nonisolated struct ActivityPeriodMeta: Decodable, Sendable, Hashable {
    let period: String
    let label: String
    let prevLabel: String?
    let rangeFrom: String
    let rangeTo: String
    let prevQuery: String?
    let nextQuery: String?
}

nonisolated struct Activity: Decodable, Sendable {
    struct Budget: Decodable, Sendable, Hashable {
        let budgetMinor: Int
        let actualMinor: Int
    }
    struct CategoryBudget: Decodable, Sendable, Hashable, Identifiable {
        let budgetId: String?
        let categoryId: String?
        let name: String
        let icon: String?
        let budgetMinor: Int
        let actualMinor: Int
        var id: String { categoryId ?? "none" }
    }
    struct Segment: Decodable, Sendable, Hashable {
        let categoryId: String?
        let color: String?
        let totalMinor: Int
    }
    struct Bar: Decodable, Sendable, Hashable, Identifiable {
        let key: String
        let label: String
        /// "W1"… on the first day of each week of a month, as the web labels it.
        let weekLabel: String?
        let today: Bool
        let totalMinor: Int
        let segments: [Segment]
        var id: String { key }
    }
    struct CategorySlice: Decodable, Sendable, Hashable, Identifiable {
        let categoryId: String?
        let name: String
        let icon: String?
        let color: String?
        let totalMinor: Int
        var id: String { categoryId ?? "none" }
    }
    struct MemberSlice: Decodable, Sendable, Hashable, Identifiable {
        let memberId: String
        let name: String
        let totalMinor: Int
        var id: String { memberId }
    }
    struct PlaceSlice: Decodable, Sendable, Hashable, Identifiable {
        let key: String
        let label: String
        let lat: Double
        let lng: Double
        let totalMinor: Int
        let count: Int
        let bbox: String
        var id: String { key }
    }

    /// The window before this one, measured over the same stretch: a month
    /// that's four days old is held against the first four days of the last.
    struct Comparison: Decodable, Sendable, Hashable {
        struct Point: Decodable, Sendable, Hashable {
            let key: String
            let totalMinor: Int
        }
        struct Category: Decodable, Sendable, Hashable {
            let categoryId: String?
            let totalMinor: Int
        }
        /// Spent in the previous window up to the same point.
        let prevMinor: Int
        /// This window is over, so the whole of the previous one is counted.
        let complete: Bool
        /// The whole previous window, one point per bar, in order.
        let points: [Point]
        /// Up to the same point, like `prevMinor`.
        let categories: [Category]
    }
    struct Shop: Decodable, Sendable, Hashable, Identifiable {
        let merchantId: String
        let name: String
        let totalMinor: Int
        let count: Int
        var id: String { merchantId }
    }

    struct Share: Decodable, Sendable, Hashable, Identifiable {
        let memberId: String
        let name: String
        let fairShareMinor: Int
        let paidMinor: Int
        /// fairShare − paid. Positive: owes the household. Negative: is owed.
        let owedMinor: Int
        var id: String { memberId }
    }
    struct Transfer: Decodable, Sendable, Hashable, Identifiable {
        let fromId: String
        let fromName: String
        let toId: String
        let toName: String
        let amountMinor: Int
        var id: String { "\(fromId)-\(toId)" }
    }
    struct Settlement: Decodable, Sendable, Hashable {
        /// What was actually used: "income" falls back to "equal" when nobody earned.
        let basis: String
        let shares: [Share]
        let transfers: [Transfer]
    }
    struct Settlements: Decodable, Sendable, Hashable {
        let equal: Settlement
        let income: Settlement
    }
    struct Lifetime: Decodable, Sendable, Hashable {
        let earnedMinor: Int
        let savedMinor: Int
        let approvedMinor: Int
        let refundedMinor: Int
        let deniedMinor: Int
        let cancelledMinor: Int
        let letGoMinor: Int
    }
    struct Choice: Decodable, Sendable, Hashable, Identifiable {
        let value: String
        let label: String
        var id: String { value }
    }
    struct Scheduled: Decodable, Sendable, Hashable, Identifiable {
        let id: String
        let period: String
        let categoryId: String?
        let categoryName: String?
        let categoryIcon: String?
        let amountMinor: Int
        let label: String
    }
    struct CategoryChoice: Decodable, Sendable, Hashable, Identifiable {
        let id: String
        let name: String
        let icon: String?
    }

    let meta: ActivityPeriodMeta
    let currency: String
    let totalMinor: Int
    let prevTotalMinor: Int
    let incomeMinor: Int
    var prevIncomeMinor = 0
    var savingsMinor = 0
    var releasedMinor = 0
    var overdraftMinor = 0
    var onHandMinor = 0
    var showBudgets = false
    var isOwner = false
    var budgetMonths: [Choice] = []
    var budgetWeeks: [Choice] = []
    var scheduledBudgets: [Scheduled] = []
    var allCategories: [CategoryChoice] = []
    var settlement: Settlements?
    var lifetime: Lifetime?
    let budget: Budget?
    let budgets: [CategoryBudget]
    let bars: [Bar]
    let categories: [CategorySlice]
    let members: [MemberSlice]
    let places: [PlaceSlice]
    let hasPlaces: Bool
    var comparison: Comparison?

    /// The comparison when it's a fair one: a year whose records only begin in
    /// its second half would make any other look extravagant.
    var fairComparison: Comparison? {
        guard let c = comparison, let first = c.points.firstIndex(where: { $0.totalMinor != 0 }) else { return nil }
        return meta.period == "year" && first >= c.points.count / 2 ? nil : c
    }
    var shops: [Shop] = []

    private enum Keys: String, CodingKey {
        case comparison, shops, currency, totalMinor, prevTotalMinor, incomeMinor, budget, budgets, bars, categories, members,
             places, hasPlaces, prevIncomeMinor, savingsMinor, releasedMinor, overdraftMinor, onHandMinor,
             showBudgets, isOwner, budgetMonths, budgetWeeks, scheduledBudgets, allCategories, settlement, lifetime
    }

    init(from decoder: Decoder) throws {
        meta = try ActivityPeriodMeta(from: decoder)
        let c = try decoder.container(keyedBy: Keys.self)
        currency = try c.decode(String.self, forKey: .currency)
        totalMinor = try c.decode(Int.self, forKey: .totalMinor)
        prevTotalMinor = try c.decode(Int.self, forKey: .prevTotalMinor)
        incomeMinor = try c.decode(Int.self, forKey: .incomeMinor)
        budget = try c.decodeIfPresent(Budget.self, forKey: .budget)
        budgets = try c.decode([CategoryBudget].self, forKey: .budgets)
        bars = try c.decode([Bar].self, forKey: .bars)
        categories = try c.decode([CategorySlice].self, forKey: .categories)
        members = try c.decode([MemberSlice].self, forKey: .members)
        places = try c.decode([PlaceSlice].self, forKey: .places)
        hasPlaces = try c.decode(Bool.self, forKey: .hasPlaces)
        // Newer fields: absent from an older server or an older offline copy.
        prevIncomeMinor = try c.decodeIfPresent(Int.self, forKey: .prevIncomeMinor) ?? 0
        savingsMinor = try c.decodeIfPresent(Int.self, forKey: .savingsMinor) ?? 0
        releasedMinor = try c.decodeIfPresent(Int.self, forKey: .releasedMinor) ?? 0
        overdraftMinor = try c.decodeIfPresent(Int.self, forKey: .overdraftMinor) ?? 0
        onHandMinor = try c.decodeIfPresent(Int.self, forKey: .onHandMinor) ?? 0
        showBudgets = try c.decodeIfPresent(Bool.self, forKey: .showBudgets) ?? !budgets.isEmpty
        isOwner = try c.decodeIfPresent(Bool.self, forKey: .isOwner) ?? false
        budgetMonths = try c.decodeIfPresent([Choice].self, forKey: .budgetMonths) ?? []
        budgetWeeks = try c.decodeIfPresent([Choice].self, forKey: .budgetWeeks) ?? []
        scheduledBudgets = try c.decodeIfPresent([Scheduled].self, forKey: .scheduledBudgets) ?? []
        allCategories = try c.decodeIfPresent([CategoryChoice].self, forKey: .allCategories) ?? []
        comparison = try c.decodeIfPresent(Comparison.self, forKey: .comparison)
        shops = try c.decodeIfPresent([Shop].self, forKey: .shops) ?? []
        settlement = try c.decodeIfPresent(Settlements.self, forKey: .settlement)
        lifetime = try c.decodeIfPresent(Lifetime.self, forKey: .lifetime)
    }
}

nonisolated struct PlacesPage: Decodable, Sendable {
    struct Point: Decodable, Sendable, Hashable, Identifiable {
        let id: String
        let itemName: String
        let lat: Double
        let lng: Double
        let amountMinor: Int
        let label: String?
        let color: String?
        let inherited: Bool
    }
    let meta: ActivityPeriodMeta
    let currency: String
    let truncated: Bool
    let points: [Point]

    private enum Keys: String, CodingKey { case currency, truncated, points }

    init(from decoder: Decoder) throws {
        meta = try ActivityPeriodMeta(from: decoder)
        let c = try decoder.container(keyedBy: Keys.self)
        currency = try c.decode(String.self, forKey: .currency)
        truncated = try c.decode(Bool.self, forKey: .truncated)
        points = try c.decode([Point].self, forKey: .points)
    }
}

/// The Activity window, as the server's own query string. Day/Week/Month/Year
/// switch it; prev/next come back from the server ready to use.
nonisolated struct PeriodQuery: Hashable, Sendable {
    var raw: String

    static func current(_ kind: String) -> PeriodQuery { PeriodQuery(raw: "period=\(kind)") }

    var items: [URLQueryItem] {
        URLComponents(string: "?\(raw)")?.queryItems ?? []
    }
}

/// What a drill-through lists: the web ledger's own filter params.
nonisolated struct LedgerFilter: Hashable, Sendable {
    let title: String
    let subtitle: String?
    let items: [URLQueryItem]
}
