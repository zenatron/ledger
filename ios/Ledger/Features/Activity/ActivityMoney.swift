import SwiftUI

/// The window's net position, set out as a sum in a printed account book.
struct NetStatement: View {
    let activity: Activity

    @Environment(\.dynamicTypeSize) private var typeSize

    private struct Line: Identifiable {
        let id: String
        let minor: Int
    }

    private var net: Int {
        activity.incomeMinor - activity.totalMinor - activity.savingsMinor + activity.releasedMinor
    }

    /// Each line carries the sign of what it does to the result.
    private var lines: [Line] {
        var out = [
            Line(id: "Came in", minor: activity.incomeMinor),
            Line(id: "Spent", minor: -activity.totalMinor),
        ]
        if activity.savingsMinor != 0 { out.append(Line(id: "Set aside in buckets", minor: -activity.savingsMinor)) }
        if activity.releasedMinor != 0 { out.append(Line(id: "Taken from buckets", minor: activity.releasedMinor)) }
        return out
    }

    private var resultLabel: String { net < 0 ? "Short" : "Left over" }
    private var resultColor: Color { net < 0 ? Palette.deny : Palette.approve }

    private var summary: String {
        let period = activity.meta.period
        if activity.incomeMinor == 0 { return "No income was recorded this \(period)." }
        let share = Double(net) / Double(activity.incomeMinor) * 100
        if activity.onHandMinor > 0 {
            let held = "\(Format.money(activity.onHandMinor, activity.currency)) is held in buckets"
            // Nothing is called free once the budget is blown.
            let over = activity.budget.map { $0.budgetMinor > 0 && $0.actualMinor > $0.budgetMinor } ?? false
            return share >= 0 && !over ? "\(held), and \(Format.pct(share)) of what came in is free." : "\(held)."
        }
        if share >= 0 { return "That is saving \(Format.pct(share)) of what came in." }
        return "More is being spent than came in this \(period)."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionTitle("In and out")
                .padding(.bottom, 10)

            if typeSize.isAccessibilitySize {
                stacked
            } else {
                ViewThatFits(in: .horizontal) {
                    columns
                    stacked
                }
            }

            Text(summary)
                .font(Typeface.body(14, relativeTo: .subheadline))
                .foregroundStyle(Palette.ink3)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 14)

            if activity.overdraftMinor > 0 {
                Text("\(Format.money(activity.overdraftMinor, activity.currency)) charged to buckets past their balance.")
                    .font(Typeface.body(14, relativeTo: .subheadline))
                    .foregroundStyle(Palette.pending)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var columns: some View {
        VStack(spacing: 0) {
            ForEach(lines) { line in
                HStack(alignment: .firstTextBaseline, spacing: 16) {
                    label(line.id)
                    Spacer(minLength: 0)
                    amount(line.minor)
                }
                .lineLimit(1)
                .padding(.vertical, 7)
                .accessibilityElement(children: .combine)
            }
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                resultName
                Spacer(minLength: 0)
                // The closing rules span the amount alone, as in an account book.
                result
                    .padding(.vertical, 8)
                    .overlay(alignment: .top) { Rule(strong: true) }
                    .overlay(alignment: .bottom) { doubleRule }
            }
            .lineLimit(1)
            .padding(.top, 4)
            .accessibilityElement(children: .combine)
        }
    }

    private var stacked: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(lines) { line in
                VStack(alignment: .leading, spacing: 2) {
                    label(line.id)
                    amount(line.minor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                .padding(.vertical, 7)
                .accessibilityElement(children: .combine)
            }
            Rule(strong: true).padding(.top, 4)
            VStack(alignment: .leading, spacing: 2) {
                resultName
                result
                    .lineLimit(1)
                    .minimumScaleFactor(0.4)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .padding(.vertical, 8)
            .accessibilityElement(children: .combine)
            doubleRule
        }
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .font(Typeface.body(17))
            .foregroundStyle(Palette.ink2)
    }

    private func amount(_ minor: Int) -> some View {
        Text(Format.signed(minor, activity.currency))
            .font(Typeface.body(17, .medium))
            .monospacedDigit()
            .foregroundStyle(Palette.ink)
            .contentTransition(.numericText(value: Double(minor)))
    }

    private var resultName: some View {
        Text(resultLabel)
            .font(Typeface.display(20, relativeTo: .title3))
            .foregroundStyle(resultColor)
    }

    private var result: some View {
        Text(Format.signed(net, activity.currency))
            .font(Typeface.display(26, relativeTo: .title2))
            .monospacedDigit()
            .foregroundStyle(resultColor)
            .contentTransition(.numericText(value: Double(net)))
    }

    /// The accountant's mark for a final total.
    private var doubleRule: some View {
        VStack(spacing: 2) {
            Rule(strong: true)
            Rule(strong: true)
        }
    }
}

/// Everything ever recorded, as a quiet table.
struct LifetimeTable: View {
    let lifetime: Activity.Lifetime
    let currency: String

    @Environment(\.dynamicTypeSize) private var typeSize

    private struct Entry: Identifiable {
        let id: String
        let hint: String
        let minor: Int
    }

    private var entries: [Entry] {
        [
            Entry(id: "Earned", hint: "Income recorded", minor: lifetime.earnedMinor),
            Entry(id: "Spent", hint: "Approved purchases", minor: lifetime.approvedMinor),
            Entry(id: "Saved", hint: "Set aside", minor: lifetime.savedMinor),
            Entry(id: "Refunded", hint: "Came back", minor: lifetime.refundedMinor),
            Entry(id: "Turned down", hint: "Requests denied", minor: lifetime.deniedMinor),
            Entry(id: "Cancelled", hint: "Voided", minor: lifetime.cancelledMinor),
            Entry(id: "Slept on and passed", hint: "Let go after waiting", minor: lifetime.letGoMinor),
        ].filter { $0.minor != 0 }
    }

    var body: some View {
        let shown = entries
        if !shown.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                SectionTitle("Since the beginning")
                    .padding(.bottom, 10)
                Rule()
                ForEach(shown) { entry in
                    row(entry)
                        .padding(.vertical, 11)
                        .accessibilityElement(children: .combine)
                    Rule()
                }
            }
        }
    }

    @ViewBuilder
    private func row(_ entry: Entry) -> some View {
        if typeSize.isAccessibilitySize {
            stacked(entry)
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    name(entry).lineLimit(1)
                    Spacer(minLength: 16)
                    amount(entry)
                }
                stacked(entry)
            }
        }
    }

    private func stacked(_ entry: Entry) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            name(entry)
            amount(entry)
                .minimumScaleFactor(0.5)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    private func name(_ entry: Entry) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(entry.id)
                .font(Typeface.body(16))
                .foregroundStyle(Palette.ink)
            Text(entry.hint)
                .font(Typeface.body(12, relativeTo: .caption))
                .foregroundStyle(Palette.ink3)
        }
    }

    private func amount(_ entry: Entry) -> some View {
        Text(Format.money(entry.minor, currency))
            .font(Typeface.body(16, .medium))
            .monospacedDigit()
            .foregroundStyle(Palette.ink)
            .lineLimit(1)
    }
}
