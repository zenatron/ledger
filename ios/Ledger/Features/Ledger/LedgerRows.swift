import SwiftUI

/// One purchase on the statement: tile, what and who, amount and state.
struct PurchaseRow: View {
    let item: PurchaseItem
    let staleAfterHours: Int
    /// In a to-do section, the line shows how long it has been waiting.
    let waiting: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            CategoryTile(emoji: item.category?.icon, symbol: item.isRefund ? "arrow.uturn.backward" : "bag")
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(item.itemName)
                        .font(Typeface.body(17, .medium))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                    if item.sealed {
                        Image(systemName: "gift.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(Palette.seal)
                            .accessibilityLabel("Gift, hidden from others")
                    }
                    if item.recurring {
                        Image(systemName: "repeat")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Palette.ink4)
                            .accessibilityLabel("Recurring")
                    }
                }
                subtitle
                    .font(Typeface.body(15))
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 4) {
                Text(Format.money(item.isRefund ? -item.amountMinor : item.amountMinor, item.currency))
                    .font(Typeface.body(17, .medium))
                    .monospacedDigit()
                    .foregroundStyle(item.state == .denied || item.state == .cancelled ? Palette.ink4 : Palette.ink)
                    .strikethrough(item.state == .denied || item.state == .cancelled, color: Palette.ink4)
                if let label = Format.stateLabel(item.state) {
                    Overline(text: label, color: stateColor)
                        .font(Typeface.body(11, .semibold, relativeTo: .caption2))
                }
            }
        }
        .contentShape(Rectangle())
    }

    private var subtitle: Text {
        // Who and when, as on the web; the place is on the detail page.
        let parts = [item.requester.name, Format.day(item.at)]
        let base = Text(parts.joined(separator: " · ")).foregroundStyle(Palette.ink3)
        guard waiting, item.state == .pendingApproval, let since = item.requestedAt else { return base }
        let stale = Date.now.timeIntervalSince(since) > Double(staleAfterHours) * 3600
        let age = Text(" · \(Format.age(since: since))\(stale ? " · stale" : "")").foregroundStyle(Palette.pending)
        return Text("\(base)\(age)")
    }

    private var stateColor: Color {
        switch item.state {
        case .pendingApproval: Palette.pending
        case .approved: Palette.approve
        case .denied: Palette.deny
        case .held: Palette.seal
        case .refunded: Palette.info
        default: Palette.ink4
        }
    }
}

/// Money moving into or out of a bucket.
struct MovementRow: View {
    let movement: BucketMovement

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            CategoryTile(emoji: nil, symbol: movement.type == "withdrawal" ? "tray.and.arrow.up" : "tray.and.arrow.down")
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(Typeface.body(17, .medium))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                Text([movement.note, Format.day(movement.at)].compactMap { $0 }.joined(separator: " · "))
                    .font(Typeface.body(15))
                    .foregroundStyle(Palette.ink3)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(Format.money(movement.amountMinor, movement.currency))
                .font(Typeface.body(17, .medium))
                .monospacedDigit()
                .foregroundStyle(Palette.ink2)
        }
    }

    private var title: String {
        switch movement.type {
        case "accrual": "Set aside for \(movement.bucket.name)"
        case "withdrawal": "Drawn from \(movement.bucket.name)"
        default: "\(movement.bucket.name) adjusted"
        }
    }
}
