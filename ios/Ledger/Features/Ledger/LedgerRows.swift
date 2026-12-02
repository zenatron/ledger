import SwiftUI

/// One purchase on the statement: tile, what and who, amount and state.
struct PurchaseRow: View {
    let item: PurchaseItem
    let staleAfterHours: Int
    /// In a to-do section, the line shows how long it has been waiting.
    let waiting: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            PurchaseThumb(item: item)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(item.itemName)
                        .font(Typeface.body(17, .medium))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                    if item.sealed {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(Palette.seal)
                            .accessibilityLabel("Sealed: hidden from some members")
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
                    .font(Typeface.body(17, .semibold))
                    .monospacedDigit()
                    .foregroundStyle(Palette.ink)
                if let label = Format.stateLabel(item.state) {
                    Overline(text: label, color: stateColor)
                        .font(Typeface.body(11, .semibold, relativeTo: .caption2))
                }
            }
        }
        .contentShape(Rectangle())
    }

    private var subtitle: Text {
        // The category's mark, who and when, as on the web; the place is on the detail page.
        let icon = item.category?.icon.map { "\($0)  " } ?? ""
        let base = Text(icon + [item.requester.name, Format.day(item.at)].joined(separator: " · "))
            .foregroundStyle(Palette.ink3)
        guard item.state == .pendingApproval, let since = item.requestedAt else { return base }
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

/// The row's picture: the purchase's photo, cropped from the top where a
/// receipt or product shot carries its identifying part, or a plain bag. A
/// refund dims the original's photo under a reversal arrow, as on the web.
struct PurchaseThumb: View {
    let item: PurchaseItem
    var size: CGFloat = 44

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
        Group {
            if let blob = item.thumbBlobId {
                AuthedImage(blobId: blob)
                    .frame(width: size, height: size, alignment: .top)
                    .clipShape(shape)
                    .saturation(item.isRefund ? 0.55 : 1)
                    .brightness(item.isRefund ? -0.15 : 0)
                    .overlay {
                        if item.isRefund {
                            Image(systemName: "arrow.counterclockwise")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(.white)
                                .shadow(radius: 2)
                        }
                    }
            } else {
                shape.fill(Palette.surface2)
                    .overlay {
                        Image(systemName: item.isRefund ? "arrow.counterclockwise" : "bag")
                            .font(.system(size: size * 0.4))
                            .foregroundStyle(Palette.ink4)
                    }
            }
        }
        .frame(width: size, height: size)
        .overlay(shape.strokeBorder(Palette.hairline, lineWidth: 0.5))
        .accessibilityHidden(true)
    }
}

/// Money moving into or out of a bucket: deliberately quieter than a
/// purchase, since it is your own money moving sideways, not spending.
struct MovementRow: View {
    let movement: BucketMovement

    var body: some View {
        let tint = movement.bucket.color.map { Palette.accent(hex: $0) } ?? Palette.seal
        HStack(alignment: .center, spacing: 14) {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(tint.opacity(0.14))
                .frame(width: 44, height: 44)
                .overlay {
                    Image(systemName: "building.columns")
                        .font(.system(size: 16))
                        .foregroundStyle(tint)
                }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(Typeface.body(16))
                    .foregroundStyle(Palette.ink2)
                    .lineLimit(1)
                Text("\(movement.note ?? "Bucket") · \(Format.day(movement.at))")
                    .font(Typeface.body(14))
                    .foregroundStyle(Palette.ink3)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Text((movement.amountMinor >= 0 ? "+" : "") + Format.money(movement.amountMinor, movement.currency))
                .font(Typeface.body(16))
                .monospacedDigit()
                .foregroundStyle(Palette.ink3)
        }
    }

    /// Read off the sign, not the type: older refunds were stored as positive withdrawals.
    private var title: String {
        if movement.amountMinor < 0 { return "Taken from \(movement.bucket.name)" }
        return movement.type == "accrual" ? "Set aside \(movement.bucket.name)" : "Added to \(movement.bucket.name)"
    }
}
