import Foundation

// Wire types for the Ledger server's /api/v1. Money is integer minor units plus
// an ISO currency; instants are ISO-8601. Mirrors src/lib/server/api/*.

nonisolated struct Me: Codable, Sendable, Hashable {
    struct Workspace: Codable, Sendable, Hashable {
        let id: String
        let slug: String
        let name: String
        let currency: String
        let timezone: String
        let accent: String
        let staleAfterHours: Int
        /// Whether purchases may carry a pin (Settings → Places on the web).
        let locationEnabled: Bool?

        /// The household's own calendar: days are the workspace's, not the phone's.
        var timeZone: TimeZone { TimeZone(identifier: timezone) ?? .current }
    }
    struct Member: Codable, Sendable, Hashable {
        let id: String
        let role: String
        let name: String
    }
    struct Category: Codable, Sendable, Hashable, Identifiable {
        let id: String
        let name: String
        let icon: String?
        let color: String?
    }
    let workspace: Workspace
    let member: Member
    let scopes: [String]
    let members: [Member]
    let categories: [Category]

    var canApprove: Bool { scopes.contains("approve") }
}

nonisolated enum PurchaseState: String, Codable, Sendable {
    case draft
    case pendingApproval = "pending_approval"
    case approved, denied, cancelled, completed, refunded, held
}

nonisolated struct PurchaseItem: Codable, Sendable, Hashable, Identifiable {
    struct Person: Codable, Sendable, Hashable {
        let memberId: String
        let name: String
    }
    struct Category: Codable, Sendable, Hashable {
        let id: String
        let name: String?
        let icon: String?
        let color: String?
    }
    let id: String
    let itemName: String
    let note: String?
    let merchantName: String?
    let placeLabel: String?
    let state: PurchaseState
    /// Signed: a refund is already negative.
    let amountMinor: Int
    let currency: String
    let requester: Person
    let category: Category?
    let thumbBlobId: String?
    let requestedAt: Date?
    let decidedAt: Date?
    let completedAt: Date?
    let createdAt: Date
    let canDecide: Bool
    let sealed: Bool
    let sealedUntil: Date?
    let recurring: Bool
    let isRefund: Bool
    let heldUntil: Date?

    /// When it happened, falling back through its lifecycle — the server's sort key.
    var at: Date { completedAt ?? decidedAt ?? requestedAt ?? createdAt }
}

nonisolated struct BucketMovement: Codable, Sendable, Hashable, Identifiable {
    struct Bucket: Codable, Sendable, Hashable {
        let id: String
        let name: String
        let color: String?
    }
    let id: String
    let at: Date
    let bucket: Bucket
    let type: String
    let amountMinor: Int
    let currency: String
    let note: String?
}

nonisolated enum LedgerEntry: Decodable, Sendable, Hashable, Identifiable {
    case purchase(PurchaseItem)
    case movement(BucketMovement)

    private enum Kind: String, Decodable { case purchase, movement }
    private enum Keys: String, CodingKey { case kind }

    init(from decoder: Decoder) throws {
        let kind = try decoder.container(keyedBy: Keys.self).decode(Kind.self, forKey: .kind)
        switch kind {
        case .purchase: self = .purchase(try PurchaseItem(from: decoder))
        case .movement: self = .movement(try BucketMovement(from: decoder))
        }
    }

    var id: String {
        switch self {
        case .purchase(let p): "p-\(p.id)"
        case .movement(let m): "m-\(m.id)"
        }
    }
}

nonisolated struct LedgerPage: Decodable, Sendable {
    struct Sections: Decodable, Sendable {
        let toDecide: [PurchaseItem]
        let yourRequests: [PurchaseItem]
        let toConfirm: [PurchaseItem]
        let sleeping: [PurchaseItem]
    }
    let sections: Sections?
    let entries: [LedgerEntry]
    let hasMore: Bool
    let total: Int
}

nonisolated struct CalDate: Codable, Sendable, Hashable {
    let y: Int
    let m: Int
    let d: Int

    var dateComponents: DateComponents { DateComponents(year: y, month: m, day: d) }
}

nonisolated struct SafeToSpend: Decodable, Sendable, Hashable {
    enum Status: String, Decodable, Sendable { case clear, tight, over }
    struct Horizon: Decodable, Sendable, Hashable {
        let from: CalDate
        let toExclusive: CalDate
    }
    struct Breakdown: Decodable, Sendable, Hashable {
        let incomeMinor: Int
        let cashSpentMinor: Int
        let cashCommittedMinor: Int
        let upcomingBillsMinor: Int
        let upcomingBillsEstimated: Bool
        let savingsMinor: Int
        let reservedMinor: Int
        let sleepingMinor: Int
        let budgetRemainingMinor: Int?
        let budgetRemainingKind: String?
    }
    let currency: String
    let freeMinor: Int
    let afterReservedMinor: Int
    let onPlanMinor: Int?
    let status: Status
    let horizon: Horizon
    let summary: String
    let breakdown: Breakdown
}

nonisolated struct PurchaseDetail: Decodable, Sendable, Hashable {
    struct Place: Decodable, Sendable, Hashable {
        let lat: Double
        let lng: Double
        let label: String?
        let source: String
    }
    struct Image: Decodable, Sendable, Hashable {
        let blobId: String
        let thumbBlobId: String
        let width: Int
        let height: Int
    }
    struct Event: Decodable, Sendable, Hashable {
        let toState: PurchaseState
        let fromState: PurchaseState?
        let actorName: String?
        let reason: String?
        let amountMinor: Int?
        let at: Date
    }
    /// What this member may do with it: the web detail page's own rules.
    struct Can: Decodable, Sendable, Hashable {
        var decide = false
        var complete = false
        var cancel = false
        var edit = false
        var addPhoto = false
        var unseal = false
        var annotate = false
        var refund = false
        var delete = false
        var hold = false
        var manageHold = false
        var appeal = false
        var overrideDenial = false
    }
    struct Bucket: Decodable, Sendable, Hashable {
        let name: String
        let balanceMinor: Int
    }
    /// The budget it would count against if it were bought now; only while it's undecided.
    struct Budget: Decodable, Sendable, Hashable {
        let name: String
        let period: String
        let budgetMinor: Int
        let spentMinor: Int
    }
    let item: PurchaseItem
    let requestedAmountMinor: Int
    let approvedAmountMinor: Int?
    let finalAmountMinor: Int?
    let approvers: [PurchaseItem.Person]
    let isMine: Bool
    let clearedAt: Date?
    let place: Place?
    let images: [Image]
    let history: [Event]
    var can = Can()
    var heldReady = false
    var parentId: String?
    var sealedFromNames: [String] = []
    var bucket: Bucket?
    var budget: Budget?

    private enum Keys: String, CodingKey {
        case requestedAmountMinor, approvedAmountMinor, finalAmountMinor, approvers, isMine
        case clearedAt, place, images, history, can, heldReady, parentId, sealedFromNames, bucket, budget
    }

    init(from decoder: Decoder) throws {
        item = try PurchaseItem(from: decoder)
        let c = try decoder.container(keyedBy: Keys.self)
        requestedAmountMinor = try c.decode(Int.self, forKey: .requestedAmountMinor)
        approvedAmountMinor = try c.decodeIfPresent(Int.self, forKey: .approvedAmountMinor)
        finalAmountMinor = try c.decodeIfPresent(Int.self, forKey: .finalAmountMinor)
        approvers = try c.decode([PurchaseItem.Person].self, forKey: .approvers)
        isMine = try c.decode(Bool.self, forKey: .isMine)
        clearedAt = try c.decodeIfPresent(Date.self, forKey: .clearedAt)
        place = try c.decodeIfPresent(Place.self, forKey: .place)
        images = try c.decode([Image].self, forKey: .images)
        history = try c.decode([Event].self, forKey: .history)
        // Absent from an older server: the app then offers only approve and deny.
        can = try c.decodeIfPresent(Can.self, forKey: .can) ?? Can()
        heldReady = try c.decodeIfPresent(Bool.self, forKey: .heldReady) ?? false
        parentId = try c.decodeIfPresent(String.self, forKey: .parentId)
        sealedFromNames = try c.decodeIfPresent([String].self, forKey: .sealedFromNames) ?? []
        bucket = try c.decodeIfPresent(Bucket.self, forKey: .bucket)
        budget = try c.decodeIfPresent(Budget.self, forKey: .budget)
    }
}

/// What the app sends to create a purchase. Mirrors POST /api/v1/purchases.
nonisolated struct NewPurchase: Encodable, Sendable {
    enum Intent: String, Encodable, Sendable { case log, request }
    struct Place: Encodable, Sendable {
        let lat: Double
        let lng: Double
        let label: String?
    }
    let intent: Intent
    let itemName: String
    /// Decimal string in the workspace currency, e.g. "42.50".
    let amount: String
    let categoryId: String?
    let merchantName: String?
    let note: String?
    /// "YYYY-MM-DD", logging only; nil means now.
    let spentOn: String?
    let place: Place?
}

nonisolated struct Created: Decodable, Sendable {
    let id: String
    let state: PurchaseState
}
