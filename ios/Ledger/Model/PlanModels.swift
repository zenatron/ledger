import Foundation

// Wire types for /api/v1/plan, /api/v1/calendar and /api/v1/income. Each is the
// web page's own load, so field names match the Svelte pages one for one.

nonisolated struct PlanPage: Decodable, Sendable {
    let recurring: RecurringPlan
    let buckets: BucketsPlan
}

nonisolated struct RecurringPlan: Decodable, Sendable {
    struct CategoryCost: Decodable, Sendable, Hashable, Identifiable {
        let key: String
        let name: String
        let icon: String?
        let color: String?
        let count: Int
        let monthlyMinor: Int
        let yearlyMinor: Int
        let chargedYearMinor: Int
        var id: String { key }
    }
    struct Category: Decodable, Sendable, Hashable, Identifiable {
        let id: String
        let name: String
        let icon: String?
        let color: String?
    }

    let currency: String
    let monthlyTotalMinor: Int
    let yearlyTotalMinor: Int
    let activeCount: Int
    let categoryCosts: [CategoryCost]
    let chargedYearMinor: Int
    let chargedFrom: String
    let chargedTo: String
    let needsConfirmingCount: Int
    let rules: [RecurringRule]
    let past: [RecurringRule]
    let categories: [Category]
    /// Active buckets the token member may charge a rule to.
    let buckets: [BucketRef]
}

nonisolated struct BucketRef: Decodable, Sendable, Hashable, Identifiable {
    let id: String
    let name: String
}

nonisolated struct RecurringRule: Decodable, Sendable, Hashable, Identifiable {
    let id: String
    let itemName: String
    let amountMinor: Int
    let monthlyMinor: Int
    let categoryKey: String
    let currency: String
    let cadence: String
    let nextAt: Date?
    let status: String
    let autoComplete: Bool
    let awaitingCount: Int
    let categoryId: String?
    let bucketId: String?
    let bucketName: String?
    let mine: Bool
    let freq: String
    let interval: Int
    let monthDay: Int?
    let byDay: [Int]
    let startDate: String?
    // Ended rules only.
    let endedAt: Date?
    let lifetimeMinor: Int?
    let chargeCount: Int?

    var paused: Bool { status == "paused" }
}

nonisolated struct BucketsPlan: Decodable, Sendable {
    struct Person: Decodable, Sendable, Hashable {
        let id: String
        let displayName: String
    }
    let currency: String
    let viewerMemberId: String
    let isOwner: Bool
    let members: [Person]
    let onHandMinor: Int
    let lifetimeSavedMinor: Int
    let buckets: [Bucket]
    /// What archived buckets still hold; part of `onHandMinor`. Absent from an older server.
    var archivedMinor: Int? = nil
    /// Put away, not gone: the owner can restore each (it comes back paused).
    var archived: [ArchivedBucket]? = nil

    struct ArchivedBucket: Decodable, Sendable, Hashable, Identifiable {
        let id: String
        let name: String
        let color: String?
        let currency: String
        let balanceMinor: Int
        let isAllowance: Bool
        let memberName: String?
        let mine: Bool
    }

    static let empty = BucketsPlan(currency: "USD", viewerMemberId: "", isOwner: false, members: [],
                                   onHandMinor: 0, lifetimeSavedMinor: 0, buckets: [])

    func name(of memberId: String) -> String {
        members.first { $0.id == memberId }?.displayName ?? "Someone"
    }

    /// The server's `describeChargeScope`: nil when anyone may charge it.
    func scopeLabel(_ b: Bucket) -> String? {
        guard let ids = b.chargeMemberIds, let owner = b.memberId else { return nil }
        let mine = owner == viewerMemberId
        if ids.isEmpty { return mine ? "Only me" : "\(name(of: owner)) only" }
        if mine {
            let others = ids.filter { $0 != viewerMemberId }
            return others.count == 1 ? "Me and \(name(of: others[0]))" : "Me and \(others.count) others"
        }
        let all = [owner] + ids
        return all.count == 2 ? "\(name(of: all[0])) and \(name(of: all[1]))" : "\(all.count) people can charge this"
    }

    /// Active members without an allowance yet: who an owner can set one up for.
    var withoutAllowance: [Person] {
        members.filter { m in !buckets.contains { $0.isAllowance && $0.memberId == m.id } }
    }
}

nonisolated struct Bucket: Decodable, Sendable, Hashable, Identifiable {
    let id: String
    let name: String
    let amountMinor: Int
    let monthlyMinor: Int
    let currency: String
    let goalCapMinor: Int?
    let color: String?
    let icon: String?
    let status: String
    let chargeMemberIds: [String]?
    let isAllowance: Bool
    let memberId: String?
    let balanceMinor: Int
    let memberName: String?
    let mine: Bool
    let nextAccrualAt: Date?
    let everAccrued: Bool
    let cadence: String
    let freq: String
    let interval: Int
    let byDay: [Int]
    let monthDay: Int?
    let startDate: String?
}

nonisolated struct CalendarMonth: Decodable, Sendable {
    struct Month: Decodable, Sendable, Hashable {
        let y: Int
        let m: Int
        let label: String
        let leadingBlanks: Int
        let inMinor: Int
        let outMinor: Int
        let prev: String
        let next: String
    }
    struct Entry: Decodable, Sendable, Hashable {
        let kind: String
        let sourceId: String
        let label: String
        let amountMinor: Int
        let direction: String
        let estimate: Bool
        let mine: Bool
    }
    struct Day: Decodable, Sendable, Hashable, Identifiable {
        let day: Int
        let weekday: Int
        let inMinor: Int
        let outMinor: Int
        let entries: [Entry]
        var id: Int { day }
    }

    let currency: String
    let month: Month
    let isThisMonth: Bool
    let todayDay: Int?
    let days: [Day]
}

nonisolated struct IncomePage: Decodable, Sendable {
    let currency: String
    let oneOffYearMinor: Int
    let entries: [IncomeEntry]
}

nonisolated struct IncomeEntry: Decodable, Sendable, Hashable, Identifiable {
    let id: String
    let source: String
    let amountMinor: Int
    let currency: String
    let receivedAt: Date
    /// "YYYY-MM-DD", the form's own date value.
    let receivedDate: String
    let cadence: String?
    let note: String?
    let memberId: String
    let memberName: String
    let mine: Bool
    let recurring: Bool
    let past: Bool
    let monthDay: Int?
}

/// A web form action, run through the API: `{ action, fields }`. A list
/// repeats the key, as a group of checkboxes does (`weekDay`).
nonisolated struct FormAction: Encodable, Sendable {
    let action: String
    let fields: [String: FormValue]
}

nonisolated enum FormValue: Encodable, Sendable, ExpressibleByStringLiteral {
    case one(String)
    case many([String])

    init(stringLiteral value: String) { self = .one(value) }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .one(let v): try c.encode(v)
        case .many(let v): try c.encode(v)
        }
    }
}

nonisolated struct ActionOK: Decodable, Sendable {
    let ok: Bool
}
