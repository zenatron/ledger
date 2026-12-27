import SwiftUI

/// What saying yes to a request does to the money it would come out of: the
/// bucket it's charged to, or else the budget it counts against.
struct RequestEffect: Equatable {
    let title: String
    /// The whole: the budget, or what the bucket holds.
    let totalMinor: Int
    /// Already gone from it.
    let spentMinor: Int
    let askMinor: Int

    var leftMinor: Int { totalMinor - spentMinor - askMinor }

    init?(_ d: PurchaseDetail) {
        askMinor = d.item.amountMinor
        if let bucket = d.bucket {
            title = "From \(bucket.name)"
            totalMinor = bucket.balanceMinor
            spentMinor = 0
        } else if let budget = d.budget {
            let period = budget.period == "week" ? "week" : "month"
            title = budget.name == "Everything" ? "This \(period)'s budget" : "\(budget.name) this \(period)"
            totalMinor = budget.budgetMinor
            spentMinor = budget.spentMinor
        } else {
            return nil
        }
    }
}

struct RequestEffectView: View {
    let effect: RequestEffect
    let currency: String
    @Environment(\.ledgerAccent) private var accent

    private var over: Bool { effect.leftMinor < 0 }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(effect.title)
                    .font(Typeface.body(15, .medium))
                    .foregroundStyle(Palette.ink2)
                Spacer(minLength: 12)
                Text("\(Format.money(effect.totalMinor, currency))")
                    .font(Typeface.body(15))
                    .foregroundStyle(Palette.ink3)
            }
            bar
            HStack(spacing: 6) {
                if over { Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 14)) }
                Text(over
                    ? "Approving goes \(Format.money(-effect.leftMinor, currency)) over"
                    : "Approving leaves \(Format.money(effect.leftMinor, currency))")
            }
            .font(Typeface.body(17, .semibold))
            .foregroundStyle(over ? Palette.deny : Palette.ink)
        }
        .monospacedDigit()
        .padding(18)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Palette.hairline))
        .accessibilityElement(children: .combine)
    }

    /// Spent so far in ink, this request in the accent, what's left as bare track.
    private var bar: some View {
        GeometryReader { geo in
            let whole = CGFloat(max(1, effect.totalMinor, effect.spentMinor + effect.askMinor))
            let width = { (minor: Int) in minor <= 0 ? 0 : max(6, geo.size.width * CGFloat(minor) / whole) }
            HStack(spacing: 2) {
                if effect.spentMinor > 0 { Capsule().fill(Palette.ink3).frame(width: width(effect.spentMinor)) }
                Capsule().fill(over ? Palette.deny : accent).frame(width: width(effect.askMinor))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Capsule().fill(Palette.surfaceHi))
            .clipShape(Capsule())
        }
        .frame(height: 10)
        .accessibilityHidden(true)
    }
}
