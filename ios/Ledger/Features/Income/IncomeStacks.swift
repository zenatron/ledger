import SwiftUI

/// The month's income as a chart you could pick up: a stack of gold coins for
/// each source, largest first, as tall as what it brings in.
struct IncomeStacks: View {
    /// Monthly sources only, in any order.
    let entries: [IncomeEntry]
    let currency: String
    let onEdit: (IncomeEntry) -> Void
    let onRemove: (IncomeEntry) -> Void

    @Environment(Session.self) private var session
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var still
    @ScaledMetric(relativeTo: .body) private var columnWidth: CGFloat = 116

    var body: some View {
        let ordered = entries.sorted { ($1.amountMinor, $0.source, $0.id) < ($0.amountMinor, $1.source, $1.id) }
        // One coin value for the whole chart, or the heights couldn't be compared.
        let digits = NewPurchaseSheet.fractionDigits(currency)
        let perMajor = (0..<digits).reduce(1) { value, _ in value * 10 }
        let coin = CoinScale.value(for: ordered.map(\.amountMinor), minorPerMajor: perMajor)
        let most = ordered.map { CoinScale.coins($0.amountMinor, value: coin) }.max() ?? 1

        if !ordered.isEmpty {
            VStack(spacing: 14) {
                if typeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 24) {
                        ForEach(ordered) { tile($0, coin: coin, most: most, asRow: true) }
                    }
                } else if ordered.count <= 3 {
                    // The canvases are all alike, so tops aligned means one ground line.
                    HStack(alignment: .top, spacing: 14) {
                        ForEach(ordered) { tile($0, coin: coin, most: most, asRow: false) }
                    }
                } else {
                    ScrollView(.horizontal) {
                        HStack(alignment: .top, spacing: 14) {
                            ForEach(ordered) { tile($0, coin: coin, most: most, asRow: false).frame(width: columnWidth) }
                        }
                    }
                    .scrollIndicators(.hidden)
                    // Out to the screen's edges, past the page's own padding.
                    .contentMargins(.horizontal, 20, for: .scrollContent)
                    .padding(.horizontal, -20)
                }
                Text("Each coin is \(Format.whole(coin, currency, grouped: true)).")
                    .font(Typeface.body(14, relativeTo: .subheadline))
                    .monospacedDigit()
                    .foregroundStyle(Palette.ink3)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func tile(_ e: IncomeEntry, coin: Int, most: Int, asRow: Bool) -> some View {
        let coins = CoinScale.coins(e.amountMinor, value: coin)
        return Button {
            guard e.mine else { return }
            onEdit(e)
        } label: {
            if asRow {
                HStack(spacing: 16) {
                    stack(coins, most: most).frame(width: 64)
                    VStack(alignment: .leading, spacing: 2) { words(e, lines: nil) }
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            } else {
                VStack(spacing: 2) {
                    stack(coins, most: most)
                        .frame(maxWidth: 120)
                        .padding(.bottom, 6)
                    words(e, lines: 2)
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
            }
        }
        .buttonStyle(StackPressStyle(still: still))
        .contextMenu {
            if e.mine {
                Button { onEdit(e) } label: { Label("Edit", systemImage: "pencil") }
                Button(role: .destructive) { onRemove(e) } label: { Label("Remove…", systemImage: "trash") }
                Divider()
            }
            Button {
                UIPasteboard.general.string = "\(e.source): \(Format.money(e.amountMinor, e.currency))"
                Haptics.tap()
            } label: { Label("Copy", systemImage: "doc.on.doc") }
        }
        .accessibilityHint(e.mine ? "Opens the entry to edit" : "")
    }

    /// Every picture leaves room for sixteen coins; trimmed, all alike, to the
    /// tallest one here (its top is at 0.188 + 0.0484 a coin: `render/stacks.py`).
    private func stack(_ coins: Int, most: Int) -> some View {
        let share = min(1, 0.21 + 0.0484 * Double(most))
        return Color.clear
            .aspectRatio(1 / (1.6 * share), contentMode: .fit)
            .overlay(alignment: .bottom) {
                Image("stack-\(coins)").resizable().aspectRatio(1 / 1.6, contentMode: .fill)
            }
            .clipped()
            .coinDrop(coins, mouth: 0.6)
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private func words(_ e: IncomeEntry, lines: Int?) -> some View {
        Text(e.source)
            .font(Typeface.body(16, .medium))
            .foregroundStyle(Palette.ink)
            .lineLimit(lines)
        Text("+" + Format.money(e.amountMinor, e.currency))
            .font(Typeface.display(19, relativeTo: .title3))
            .monospacedDigit()
            .foregroundStyle(Palette.approve)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .contentTransition(still ? .identity : .numericText(value: Double(e.amountMinor)))
        Text("\(e.memberName.split(separator: " ").first.map(String.init) ?? e.memberName) · \(arrival(e))")
            .font(Typeface.body(14, relativeTo: .subheadline))
            .monospacedDigit()
            .foregroundStyle(Palette.ink3)
            .lineLimit(lines)
    }

    /// The next day it lands, in the household's calendar; how often, if it has no set day.
    private func arrival(_ e: IncomeEntry) -> String {
        let calendar = session.me?.calendar ?? .current
        // A source that starts later can't arrive before it starts.
        let start = session.me?.date(ymd: e.receivedDate) ?? e.receivedAt
        guard let date = Self.nextArrival(monthDay: e.monthDay, after: max(.now, start), calendar: calendar) else {
            return e.cadence ?? Format.day(e.receivedAt)
        }
        var style = Date.FormatStyle.dateTime.month(.abbreviated).day()
        style.timeZone = calendar.timeZone
        return date.formatted(style)
    }

    /// The first day on or after `after` that falls on `monthDay`. As the server's
    /// `clampDay` has it: -1 is the last day, and a day past a short month's end
    /// lands on that end.
    nonisolated static func nextArrival(monthDay: Int?, after: Date, calendar: Calendar) -> Date? {
        guard let monthDay, monthDay == -1 || (1...31).contains(monthDay) else { return nil }
        let today = calendar.startOfDay(for: after)
        guard let thisMonth = calendar.date(from: calendar.dateComponents([.year, .month], from: today)) else { return nil }
        // This month, or failing that the next one.
        for offset in 0...1 {
            guard let month = calendar.date(byAdding: .month, value: offset, to: thisMonth),
                  let days = calendar.range(of: .day, in: .month, for: month)?.count,
                  let date = calendar.date(byAdding: .day, value: (monthDay == -1 ? days : min(monthDay, days)) - 1, to: month)
            else { continue }
            if calendar.startOfDay(for: date) >= today { return date }
        }
        return nil
    }
}

/// What one coin stands for.
nonisolated enum CoinScale {
    /// The tallest stack there is a picture of.
    static let tallest = 16

    /// The smallest round value (1, 2 or 5 times a power of ten in whole money)
    /// that keeps the largest amount within the tallest stack. In minor units.
    static func value(for amounts: [Int], minorPerMajor: Int) -> Int {
        let largest = amounts.max() ?? 0
        var magnitude = max(1, minorPerMajor)
        while true {
            for step in [1, 2, 5] where coins(largest, value: step * magnitude) <= tallest {
                return step * magnitude
            }
            magnitude *= 10
        }
    }

    /// To the nearest coin, but never none: a source that exists shows.
    static func coins(_ amount: Int, value: Int) -> Int {
        max(1, Int((Double(amount) / Double(value)).rounded()))
    }
}

private struct StackPressStyle: ButtonStyle {
    let still: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !still ? 0.98 : 1)
            .opacity(configuration.isPressed && still ? 0.7 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
