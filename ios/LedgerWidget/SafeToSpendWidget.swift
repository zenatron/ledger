import SwiftUI
import WidgetKit

/// Harmony's number on the home and lock screens: what's free to spend for
/// the rest of the month. It fetches the figure itself when the phone is
/// unlocked (the token is only readable then) and otherwise shows the last
/// one the app or the widget saw, saying how old it is.
@main
struct LedgerWidgets: WidgetBundle {
    var body: some Widget {
        SafeToSpendWidget()
    }
}

struct SafeToSpendWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetBridge.kind, provider: Provider()) { entry in
            SafeToSpendView(entry: entry)
        }
        .configurationDisplayName("Safe to Spend")
        .description("What's free to spend for the rest of the month.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryInline])
    }
}

struct Entry: TimelineEntry {
    let date: Date
    let snapshot: WidgetBridge.Snapshot?
    /// Settings → Face ID to show Safe to Spend: masked here too.
    let hidden: Bool

    static let sample = Entry(
        date: .now,
        snapshot: .init(workspaceName: "Household", accent: "#C9700A", currency: "USD", freeMinor: 84_250,
                        status: "clear", summary: "Comfortably on track for the month.", through: "", savedAt: .now),
        hidden: false)
}

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> Entry { .sample }

    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
        if context.isPreview { return completion(.sample) }
        completion(Entry(date: .now, snapshot: WidgetBridge.load(), hidden: WidgetBridge.hidden))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        Task {
            let fresh = await Self.fetch()
            let entry = Entry(date: .now, snapshot: fresh ?? WidgetBridge.load(), hidden: WidgetBridge.hidden)
            // Every half hour; the app also asks for a redraw when the figure changes.
            completion(Timeline(entries: [entry], policy: .after(.now.addingTimeInterval(30 * 60))))
        }
    }

    private struct Wire: Decodable {
        struct Day: Decodable { let y: Int; let m: Int; let d: Int }
        struct Horizon: Decodable { let toExclusive: Day }
        let currency: String
        let freeMinor: Int
        let status: String
        let summary: String
        let horizon: Horizon
    }

    /// The figure straight from the server, or nil (locked, offline, signed out).
    static func fetch() async -> WidgetBridge.Snapshot? {
        guard let raw = WidgetBridge.server, let base = URL(string: raw),
              let token = Keychain.read(account: "api") else { return nil }
        var req = URLRequest(url: base.appending(path: "api/v1/safe-to-spend"), timeoutInterval: 15)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        guard let (data, response) = try? await URLSession.shared.data(for: req),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let w = try? JSONDecoder().decode(Wire.self, from: data) else { return nil }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let end = cal.date(from: DateComponents(year: w.horizon.toExclusive.y, month: w.horizon.toExclusive.m,
                                                day: w.horizon.toExclusive.d))
            .flatMap { cal.date(byAdding: .day, value: -1, to: $0) }
        let through = end.map { d -> String in
            let p = cal.dateComponents([.year, .month, .day], from: d)
            return String(format: "%04d-%02d-%02d", p.year ?? 0, p.month ?? 0, p.day ?? 0)
        } ?? ""
        let previous = WidgetBridge.load()
        let snapshot = WidgetBridge.Snapshot(
            workspaceName: previous?.workspaceName ?? "Ledger", accent: previous?.accent ?? "#C9700A",
            currency: w.currency, freeMinor: w.freeMinor, status: w.status, summary: w.summary,
            through: through, savedAt: .now)
        WidgetBridge.save(snapshot)
        return snapshot
    }
}

// MARK: views

struct SafeToSpendView: View {
    let entry: Entry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            switch family {
            case .accessoryInline: inline
            case .accessoryRectangular: rectangular
            case .systemMedium: medium
            default: small
            }
        }
        .containerBackground(for: .widget) { background }
    }

    private var accent: Color { Palette.accent(hex: entry.snapshot?.accent ?? "#C9700A") }

    private var amount: String {
        guard let s = entry.snapshot else { return "—" }
        if entry.hidden { return "\(symbol(s.currency))••••" }
        return Self.money(s.freeMinor, s.currency)
    }

    private var amountColor: Color {
        entry.snapshot?.status == "over" && !entry.hidden ? Palette.deny : Palette.ink
    }

    private var through: String {
        guard let s = entry.snapshot, !s.through.isEmpty else { return "this month" }
        let parts = s.through.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return "this month" }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let d = cal.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) ?? .now
        var f = Date.FormatStyle.dateTime.month(.abbreviated).day()
        f.timeZone = cal.timeZone
        return "through \(d.formatted(f))"
    }

    /// "as of 2h ago" once the figure is more than an hour old.
    private var staleness: String? {
        guard let at = entry.snapshot?.savedAt, entry.date.timeIntervalSince(at) > 3600 else { return nil }
        return "as of \(at.formatted(.relative(presentation: .named)))"
    }

    @ViewBuilder
    private var background: some View {
        if family == .systemSmall || family == .systemMedium {
            ZStack {
                Palette.surface
                RadialGradient(colors: [accent.opacity(0.18), .clear], center: .topTrailing, startRadius: 0, endRadius: 220)
            }
        } else {
            Color.clear
        }
    }

    private var mark: some View {
        let name = entry.snapshot?.workspaceName ?? "Ledger"
        return RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(accent)
            .overlay(Text(String(name.prefix(1)).uppercased()).font(Typeface.display(13)).foregroundStyle(.white))
            .frame(width: 22, height: 22)
    }

    private var figure: some View {
        Text(amount)
            .font(Typeface.display(32))
            .monospacedDigit()
            .foregroundStyle(amountColor)
            .lineLimit(1)
            .minimumScaleFactor(0.45)
            .privacySensitive()
            .contentTransition(.numericText())
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: 2) {
            mark
            Spacer(minLength: 0)
            Text("SAFE TO SPEND")
                .font(Typeface.body(10, .semibold, relativeTo: .caption2))
                .tracking(1.4)
                .foregroundStyle(Palette.ink3)
            figure
            Text(staleness ?? through)
                .font(Typeface.body(12, relativeTo: .caption))
                .foregroundStyle(Palette.ink3)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private var medium: some View {
        HStack(alignment: .top, spacing: 16) {
            small
            VStack(alignment: .leading, spacing: 6) {
                Spacer(minLength: 0)
                if entry.snapshot == nil {
                    Text("Open Ledger and sign in to see what's safe to spend.")
                } else if entry.hidden {
                    Text("Behind Face ID. Open Ledger to see it.")
                } else if let s = entry.snapshot {
                    Label { Text(s.summary) } icon: { Image(systemName: "sparkles") }
                        .foregroundStyle(accent)
                        .privacySensitive()
                }
            }
            .font(Typeface.body(14, relativeTo: .footnote))
            .foregroundStyle(Palette.ink2)
            .lineLimit(5)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Safe to spend").font(.caption).widgetAccentable()
            Text(amount)
                .font(Typeface.display(22, relativeTo: .title3))
                .monospacedDigit()
                .minimumScaleFactor(0.6)
                .privacySensitive()
            Text(staleness ?? through).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var inline: some View {
        Text("\(amount) safe to spend").privacySensitive()
    }

    private func symbol(_ currency: String) -> String {
        Self.money(0, currency).filter { !$0.isNumber && $0 != "." && $0 != "," && !$0.isWhitespace }
    }

    static func money(_ minor: Int, _ currency: String) -> String {
        let f = NumberFormatter()
        f.numberStyle = .currency
        f.currencyCode = currency
        let value = Decimal(minor) / pow(10, f.maximumFractionDigits)
        return f.string(from: value as NSDecimalNumber) ?? "\(minor)"
    }
}

#Preview(as: .systemSmall) {
    SafeToSpendWidget()
} timeline: {
    Entry.sample
}
