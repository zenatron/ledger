import SwiftUI

/// How much of a month's income is already spoken for: standing charges, what
/// goes into buckets, and what's left before everyday spending.
struct IncomeUses: View {
    /// Regular monthly income of the whole household.
    let monthlyMinor: Int
    let currency: String
    let plan: PlanPage
    let onOpenPlan: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var shareWidth: CGFloat = 44

    private struct Use: Identifiable {
        let id: String
        let name: String
        let color: Color
        let minor: Int
        var opensPlan = true
    }

    /// Already leaves out paused and ended rules (domain/recurrence/cost.ts).
    private var charges: Int { plan.recurring.monthlyTotalMinor }

    /// What buckets take from income beyond the charges paid out of them, and
    /// whether any such charge was taken off so it isn't counted twice.
    private var intoBuckets: (minor: Int, overlaps: Bool) {
        var total = 0
        var overlaps = false
        for bucket in plan.buckets.buckets where bucket.status == "active" {
            let drawn = plan.recurring.rules
                .filter { !$0.paused && $0.bucketId == bucket.id }
                .reduce(0) { $0 + $1.monthlyMinor }
            // At its goal nothing more goes in, except to replace what charges
            // take out, and that is already under Charges.
            if let goal = bucket.goalCapMinor, goal > 0, bucket.balanceMinor >= goal { continue }
            total += max(0, bucket.monthlyMinor - drawn)
            if drawn > 0 && bucket.monthlyMinor > 0 { overlaps = true }
        }
        return (total, overlaps)
    }

    var body: some View {
        let buckets = intoBuckets
        let committed = charges + buckets.minor
        if monthlyMinor > 0 && committed > 0 {
            content(buckets: buckets, committed: committed)
        }
    }

    private func content(buckets: (minor: Int, overlaps: Bool), committed: Int) -> some View {
        let left = monthlyMinor - committed
        let over = left < 0
        var uses: [Use] = []
        if charges > 0 { uses.append(Use(id: "charges", name: "Charges", color: Palette.ink2, minor: charges)) }
        if buckets.minor > 0 { uses.append(Use(id: "buckets", name: "Into buckets", color: Palette.ink4, minor: buckets.minor)) }
        if !over { uses.append(Use(id: "left", name: "Left over", color: Palette.surfaceHi, minor: left, opensPlan: false)) }
        let labels = shares(of: uses.map(\.minor), adding: !over)

        return VStack(alignment: .leading, spacing: 0) {
            SectionTitle("Already spoken for")
            summary(committed: committed, left: left)
                .font(Typeface.body(16))
                .monospacedDigit()
                .foregroundStyle(Palette.ink3)
                .padding(.top, 4)
            if over {
                Text("That's \(Format.money(-left, currency)) more than comes in.")
                    .font(Typeface.body(16, .medium))
                    .monospacedDigit()
                    .foregroundStyle(Palette.deny)
                    .padding(.top, 4)
            }
            glossy(Ribbon(parts: uses.map { .init(id: $0.id, color: $0.color, minor: $0.minor) }, height: 16))
                .padding(.top, 14)
                .padding(.bottom, 8)
            ForEach(Array(zip(uses, labels)), id: \.0.id) { use, share in
                row(use, share: share)
            }
            if !over || buckets.overlaps {
                // "Left over" must not read as Safe to Spend, which counts spending.
                Text([over ? nil : "Left over is before everyday spending, so it isn't Safe to Spend.",
                      buckets.overlaps ? "Charges paid from a bucket are counted once." : nil]
                    .compactMap { $0 }.joined(separator: " "))
                    .font(Typeface.body(13, relativeTo: .footnote))
                    .foregroundStyle(Palette.ink3)
                    .padding(.top, 6)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Round like the other things here: light along the top, its own shade below.
    private func glossy(_ ribbon: Ribbon) -> some View {
        ribbon
            .overlay {
                LinearGradient(colors: [.white.opacity(0.45), .white.opacity(0.05), .black.opacity(0.18)], startPoint: .top, endPoint: .bottom)
                    .mask(ribbon)
            }
            .compositingGroup()
            .shadow(color: .black.opacity(0.16), radius: 2, y: 2)
    }

    private func summary(committed: Int, left: Int) -> Text {
        let spoken = amount(committed)
        let income = amount(monthlyMinor)
        return left < 0
            ? Text("\(spoken) against \(income) a month")
            : Text("\(spoken) of \(income), which leaves \(amount(left))")
    }

    private func amount(_ minor: Int) -> Text {
        Text(Format.money(minor, currency)).fontWeight(.semibold).foregroundStyle(Palette.ink)
    }

    /// Whole percents of income. When the parts add up to the income, the
    /// rounding is shared out so the column never shows more than 100; anything
    /// above zero but under one reads "<1%" and is counted as one.
    private func shares(of parts: [Int], adding toWhole: Bool) -> [String] {
        let exact = parts.map { Double($0) * 100 / Double(monthlyMinor) }
        let tiny = exact.map { $0 > 0 && $0 < 1 }
        var whole = exact.map { Int(toWhole ? $0.rounded(.down) : $0.rounded()) }
        if toWhole {
            let spare = 100 - whole.reduce(0, +) - tiny.filter { $0 }.count
            let order = exact.indices
                .filter { !tiny[$0] && exact[$0] > 0 }
                .sorted { exact[$0] - exact[$0].rounded(.down) > exact[$1] - exact[$1].rounded(.down) }
            for i in order.prefix(max(0, spare)) { whole[i] += 1 }
        }
        return exact.indices.map { tiny[$0] ? "<1%" : "\(whole[$0])%" }
    }

    @ViewBuilder
    private func row(_ use: Use, share: String) -> some View {
        let spoken = "\(use.name), \(Format.money(use.minor, currency)), \(share == "<1%" ? "less than 1%" : share) of income"
        if use.opensPlan {
            Button(action: onOpenPlan) { line(use, share: share) }
                .buttonStyle(RowPressStyle())
                .accessibilityLabel(spoken)
                .accessibilityHint("Opens Plan")
        } else {
            line(use, share: share)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(spoken)
        }
    }

    private func line(_ use: Use, share: String) -> some View {
        let stacked = typeSize.isAccessibilitySize
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
        return HStack(spacing: 10) {
            Circle().fill(use.color).frame(width: 10, height: 10)
            layout {
                Text(use.name)
                    .font(Typeface.body(17, .medium))
                    .foregroundStyle(Palette.ink)
                if !stacked { Spacer(minLength: 8) }
                Text(Format.money(use.minor, currency))
                    .font(Typeface.body(17, .semibold))
                    .foregroundStyle(Palette.ink)
                Text(share)
                    .font(Typeface.body(15))
                    .foregroundStyle(Palette.ink3)
                    .frame(minWidth: stacked ? nil : shareWidth, alignment: .trailing)
            }
            .monospacedDigit()
            .multilineTextAlignment(.leading)
            if stacked { Spacer(minLength: 8) }
            // Kept, unseen, on the row that goes nowhere so the figures line up.
            Chevron().opacity(use.opensPlan ? 1 : 0)
        }
        .padding(.vertical, 11)
        .frame(minHeight: 48)
        .contentShape(Rectangle())
    }
}
