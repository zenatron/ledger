import Foundation

/// Money, dates and states as the web app words them.
enum Format {
    private static var currencyFormatters: [String: NumberFormatter] = [:]

    private static func formatter(_ currency: String) -> NumberFormatter {
        if let f = currencyFormatters[currency] { return f }
        let f = NumberFormatter()
        f.numberStyle = .currency
        f.currencyCode = currency
        currencyFormatters[currency] = f
        return f
    }

    /// Minor units → "$1,234.56", using the currency's own number of decimals.
    static func money(_ minor: Int, _ currency: String) -> String {
        let f = formatter(currency)
        let value = Decimal(minor) / pow(10, f.maximumFractionDigits)
        return f.string(from: value as NSDecimalNumber) ?? "\(minor)"
    }

    /// The same figure with its parts marked (currency sign, cents), for setting them apart.
    static func parts(_ minor: Int, _ currency: String) -> AttributedString {
        let digits = formatter(currency).maximumFractionDigits
        return (Decimal(minor) / pow(10, digits)).formatted(.currency(code: currency).attributed)
    }

    /// "+$12.00", "−$4.50", "$0.00": a figure that is added to or taken from a total.
    static func signed(_ minor: Int, _ currency: String) -> String {
        (minor > 0 ? "+" : minor < 0 ? "−" : "") + money(abs(minor), currency)
    }

    /// The web's formatPct: "12%", "1.5k%".
    static func pct(_ value: Double) -> String {
        if value >= 1_000_000 { return trim(value / 1_000_000) + "M%" }
        if value >= 1000 { return trim(value / 1000) + "k%" }
        return "\(Int(value.rounded()))%"
    }

    private static func trim(_ v: Double) -> String {
        let s = String(format: "%.1f", v)
        return s.hasSuffix(".0") ? String(s.dropLast(2)) : s
    }

    /// "$5000": whole units, no grouping, for a calendar square's tiny figure.
    static func whole(_ minor: Int, _ currency: String, grouped: Bool = false) -> String {
        let f = formatter(currency)
        let digits = f.maximumFractionDigits
        let w = NumberFormatter()
        w.numberStyle = .currency
        w.currencyCode = currency
        w.maximumFractionDigits = 0
        w.usesGroupingSeparator = grouped
        let value = (Decimal(minor) / pow(10, digits)) as NSDecimalNumber
        return w.string(from: value) ?? "\(minor)"
    }

    /// "Sep 10", with the year only when it isn't this year.
    static func day(_ date: Date) -> String {
        let sameYear = Calendar.current.isDate(date, equalTo: .now, toGranularity: .year)
        return date.formatted(sameYear ? .dateTime.month(.abbreviated).day() : .dateTime.month(.abbreviated).day().year())
    }

    /// "2d", "5h", "just now" — the age of a waiting request.
    static func age(since date: Date, now: Date = .now) -> String {
        let s = max(0, now.timeIntervalSince(date))
        if s < 3600 { return "\(max(1, Int(s / 60)))m" }
        if s < 86_400 { return "\(Int(s / 3600))h" }
        return "\(Int(s / 86_400))d"
    }

    static func stateLabel(_ state: PurchaseState) -> String? {
        switch state {
        case .pendingApproval: "Pending"
        case .approved: "Approved"
        case .denied: "Denied"
        case .cancelled: "Cancelled"
        case .refunded: "Refunded"
        case .held: "Sleeping"
        case .draft: "Draft"
        case .completed: nil
        }
    }

    static func historyVerb(_ state: PurchaseState) -> String {
        switch state {
        case .pendingApproval: "Requested"
        case .approved: "Approved"
        case .denied: "Denied"
        case .cancelled: "Cancelled"
        case .completed: "Bought"
        case .refunded: "Refunded"
        case .held: "Slept on"
        case .draft: "Drafted"
        }
    }
}
