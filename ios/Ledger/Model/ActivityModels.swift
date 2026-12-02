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

    let meta: ActivityPeriodMeta
    let currency: String
    let totalMinor: Int
    let prevTotalMinor: Int
    let incomeMinor: Int
    let budget: Budget?
    let budgets: [CategoryBudget]
    let bars: [Bar]
    let categories: [CategorySlice]
    let members: [MemberSlice]
    let places: [PlaceSlice]
    let hasPlaces: Bool

    private enum Keys: String, CodingKey {
        case currency, totalMinor, prevTotalMinor, incomeMinor, budget, budgets, bars, categories, members,
             places, hasPlaces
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
