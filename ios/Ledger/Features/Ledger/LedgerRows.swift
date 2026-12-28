import SwiftUI

/// Where a row sits, and so what its surroundings already say about it.
enum RowPlace {
    /// Under its day's heading: the date goes without saying.
    case day
    /// In a to-do section: the heading says the state, the row how long it's waited.
    case todo
    /// In a filtered list, with nothing around it to lean on.
    case list
}

/// One purchase on the statement: its mark, what and who, amount and state.
struct PurchaseRow: View {
    let item: PurchaseItem
    let staleAfterHours: Int
    let place: RowPlace
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // At the largest text the figure gets its own line rather than squeezing the name.
        let large = typeSize.isAccessibilitySize
        let layout = large ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 14))
        layout {
            PurchaseThumb(item: item)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(item.itemName)
                        .font(Typeface.body(17, .medium))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(lines)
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
                    .lineLimit(lines)
            }
            if !large { Spacer(minLength: 8) }
            VStack(alignment: large ? .leading : .trailing, spacing: 3) {
                Text(Format.money(item.amountMinor, item.currency))
                    .font(Typeface.body(17, .semibold))
                    .monospacedDigit()
                    .foregroundStyle(unspent ? Palette.ink3 : Palette.ink)
                    .strikethrough(item.state == .denied || item.state == .cancelled, color: Palette.ink4)
                if let state {
                    Text(state.word)
                        .font(Typeface.body(13, .medium, relativeTo: .footnote))
                        .foregroundStyle(state.color)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    private var lines: Int { typeSize.isAccessibilitySize ? 2 : 1 }

    /// No money has moved, so the figure is quieter and the day's total leaves it out.
    private var unspent: Bool {
        guard place != .todo else { return false }
        return item.state != .completed && item.state != .refunded
    }

    /// Said only when it's news: bought is the ordinary case, and a to-do
    /// section's heading has said it already.
    private var state: (word: String, color: Color)? {
        guard place != .todo else { return nil }
        return switch item.state {
        case .completed: nil
        // Allowed but not bought, or charged on schedule and nobody has said what it came to.
        case .approved: (item.recurring ? "To confirm" : "To buy", Palette.ink3)
        case .pendingApproval: ("Pending", Palette.pending)
        case .denied: ("Denied", Palette.deny)
        case .held: ("Sleeping", Palette.seal)
        case .refunded: ("Refunded", Palette.info)
        case .cancelled: ("Cancelled", Palette.ink3)
        case .draft: ("Draft", Palette.ink3)
        }
    }

    /// Who, then the most useful thing the surroundings don't say.
    private var subtitle: Text {
        let who = Text(item.requester.name).foregroundStyle(Palette.ink3)
        if place == .todo, item.state == .pendingApproval, let since = item.requestedAt {
            let stale = Date.now.timeIntervalSince(since) > Double(staleAfterHours) * 3600
            let wait = Text(Self.waited(since)).foregroundStyle(stale ? Palette.pending : Palette.ink3)
            return Text("\(who) · \(wait)")
        }
        let rest: String? = place == .day ? (item.merchantName ?? item.category?.name) : Format.day(item.at)
        // A shop's own name is often the item's too; once is enough.
        guard let rest, rest.caseInsensitiveCompare(item.itemName) != .orderedSame else { return who }
        return Text("\(who) · \(Text(rest).foregroundStyle(Palette.ink3))")
    }

    /// "asked today" · "waiting 1 day" · "waiting 32 days".
    private static func waited(_ since: Date) -> String {
        let cal = Calendar.current
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: since), to: cal.startOfDay(for: .now)).day ?? 0
        return days <= 0 ? "asked today" : "waiting \(days) \(days == 1 ? "day" : "days")"
    }
}

/// A request as a slip of paper waiting on the desk for its stamp.
struct DecisionSlip: View {
    let item: PurchaseItem
    let staleAfterHours: Int
    var verdict: Verdict?
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        PurchaseRow(item: item, staleAfterHours: staleAfterHours, place: .todo)
            .padding(.horizontal, 12)
            .padding(.top, 9)
            .padding(.bottom, 13)
            .background(SlipShape(tooth: 5).fill(Palette.surface).shadow(color: .black.opacity(0.12), radius: 4, y: 2))
            .overlay {
                if let verdict {
                    StampMark(verdict: verdict)
                        .scaleEffect(0.55)
                        .transition(still ? .opacity : .scale(scale: 1.7).combined(with: .opacity))
                        .accessibilityHidden(true)
                }
            }
    }
}

/// Slips sit apart on the desk; ordinary rows are ruled.
struct TodoRowStyle: ViewModifier {
    let slip: Bool

    func body(content: Content) -> some View {
        if slip {
            content
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
        } else {
            content.ledgerRowStyle()
        }
    }
}

/// The row's picture: the purchase's photo, cropped from the top where a
/// receipt or product shot carries its identifying part; else the shop's or
/// service's own icon, its category's emoji, or a plain bag. A refund dims
/// what was bought under a reversal arrow, as on the web.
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
                    .overlay(shape.strokeBorder(Palette.hairline, lineWidth: 0.5))
            } else {
                ServiceMark(label: ServiceMark.known(item.merchantName, item.itemName), emoji: item.category?.icon,
                            symbol: "bag", tint: item.category?.color.map { Palette.tint($0) }, size: size)
            }
        }
        .saturation(item.isRefund ? 0.55 : 1)
        .overlay {
            if item.isRefund {
                shape.fill(.black.opacity(0.4))
                Image(systemName: "arrow.counterclockwise")
                    .font(.system(size: size * 0.4, weight: .semibold))
                    .foregroundStyle(.white)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Money moving into or out of a bucket: deliberately quieter than a
/// purchase, since it is your own money moving sideways, not spending.
struct MovementRow: View {
    let movement: BucketMovement
    let place: RowPlace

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
                Text([movement.note ?? "Bucket", place == .day ? nil : Format.day(movement.at)].compactMap { $0 }.joined(separator: " · "))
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
