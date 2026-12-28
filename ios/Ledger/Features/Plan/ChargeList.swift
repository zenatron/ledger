import SwiftUI

/// Everything charged on a schedule, soonest first: what it is, when it's
/// next due, and what it costs, as a bundle of coupons. Ordered by date, size or category.
struct ChargeList: View {
    let plan: RecurringPlan
    let onAdd: () -> Void
    let onEdit: (RecurringRule) -> Void
    let onRestart: (RecurringRule) -> Void
    let onAct: (_ action: String, RecurringRule) -> Void
    let onEnd: (RecurringRule) -> Void
    let onShow: (LedgerFilter) -> Void

    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage("ChargeOrder") private var order = Order.date
    @State private var showEnded = false

    enum Order: String, CaseIterable {
        case date, amount, category
        var label: String {
            switch self {
            case .date: "By date"
            case .amount: "By amount"
            case .category: "By category"
            }
        }
    }

    private var active: [RecurringRule] {
        let rules = plan.rules.filter { !$0.paused }
        return switch order {
        case .date: rules.sorted { ($0.nextAt ?? .distantFuture, $0.itemName) < ($1.nextAt ?? .distantFuture, $1.itemName) }
        // What each comes to a month, so a yearly bill sits where it belongs.
        case .amount, .category: rules.sorted { ($1.monthlyMinor, $0.itemName) < ($0.monthlyMinor, $1.itemName) }
        }
    }

    var body: some View {
        let paused = plan.rules.filter(\.paused)
        VStack(alignment: .leading, spacing: 0) {
            let empty = plan.rules.isEmpty && plan.past.isEmpty
            let ordered = plan.rules.count > 1
            // The order drops below the total when the words need the room.
            let large = typeSize.isAccessibilitySize
            HStack(spacing: 10) {
                SectionTitle("Charges")
                Spacer()
                if ordered && !large { orderMenu }
                if !empty { Button(action: onAdd) { AddMark() }.addStyle("New charge") }
            }
            if empty {
                EmptyCard(art: "statements", title: "No charges yet",
                          text: "Rent, subscriptions and bills that repeat, charged to the ledger on schedule.",
                          action: ("Add a Charge", onAdd))
                    .padding(.top, 14)
            } else {
                Text("\(Text(Format.money(plan.monthlyTotalMinor, plan.currency)).fontWeight(.semibold).foregroundStyle(Palette.ink)) a month · \(Format.money(plan.yearlyTotalMinor, plan.currency)) a year")
                    .font(Typeface.body(16))
                    .monospacedDigit()
                    .foregroundStyle(Palette.ink3)
                    .padding(.top, 4)
                    .padding(.bottom, 14)
                if ordered && large { orderMenu.padding(.bottom, 14) }

                if order == .category {
                    byCategory
                    if !paused.isEmpty { bundle(paused).padding(.top, 18) }
                } else {
                    bundle(active + paused)
                }

                if plan.chargedYearMinor > 0 { charged }
                if !plan.past.isEmpty { ended }
            }
        }
    }

    private var orderMenu: some View {
        Menu {
            Picker("Order", selection: $order.animation(.snappy(duration: 0.24))) {
                ForEach(Order.allCases, id: \.self) { Text($0.label).tag($0) }
            }
        } label: { GlassMenuLabel(order.label) }
        .buttonStyle(.glass)
        .sensoryFeedback(.selection, trigger: order)
        .accessibilityLabel("Order, \(order.label)")
    }

    // MARK: by category

    private var byCategory: some View {
        VStack(alignment: .leading, spacing: 0) {
            if plan.categoryCosts.count > 1 {
                Ribbon(parts: plan.categoryCosts.map { .init(id: $0.key, color: Palette.tint($0.color), minor: $0.monthlyMinor) }, height: 14)
                    .padding(.vertical, 8)
            }
            ForEach(plan.categoryCosts) { c in
                Button {
                    onShow(history(title: c.name, extra: [.init(name: "category", value: c.key)]))
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Circle().fill(Palette.tint(c.color)).frame(width: 10, height: 10)
                            .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
                        Text(c.name).font(Typeface.body(17, .semibold)).foregroundStyle(Palette.ink)
                        Spacer(minLength: 8)
                        Text("\(Format.money(c.monthlyMinor, plan.currency)) a month")
                            .font(Typeface.body(15))
                            .monospacedDigit()
                            .foregroundStyle(Palette.ink3)
                    }
                    .padding(.top, 18)
                    .padding(.bottom, 8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(RowPressStyle())
                .accessibilityHint("Show the last 12 months")
                bundle(active.filter { $0.categoryKey == c.key })
            }
        }
    }

    // MARK: rows

    /// Coupons still joined, one under another.
    @ViewBuilder
    private func bundle(_ rules: [RecurringRule]) -> some View {
        if !rules.isEmpty {
            VStack(spacing: 0) {
                ForEach(Array(rules.enumerated()), id: \.element.id) { i, rule in row(rule).tearsFromAbove(i > 0) }
            }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .background {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Palette.surface)
                    .shadow(color: .black.opacity(0.09), radius: 10, y: 5)
            }
        }
    }

    private func row(_ rule: RecurringRule) -> some View {
        let cat = plan.categories.first { $0.id == rule.categoryKey }
        let stacked = typeSize.isAccessibilitySize
        // Large type needs the width for the name, so the amount drops below it.
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 8))
        return Button { if rule.mine { onEdit(rule) } } label: {
            Coupon {
                if rule.paused {
                    StubStamp(text: "Paused")
                } else if let next = rule.nextAt {
                    StubDate(top: next.formatted(.dateTime.month(.abbreviated)), big: next.formatted(.dateTime.day()))
                }
            } content: {
                HStack(spacing: 12) {
                    ServiceMark(label: rule.itemName, emoji: cat?.icon, tint: cat.map { Palette.tint($0.color) }, size: 38)
                        .saturation(rule.paused ? 0 : 1)
                    layout {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(rule.itemName)
                                .font(Typeface.body(17, .medium))
                                .foregroundStyle(Palette.ink)
                            if rule.paused && stacked { StateChip(text: "Paused") }
                            if rule.awaitingCount > 0 { StateChip(text: "To confirm", color: Palette.pending, filled: true) }
                            let words = detail(rule, dated: stacked)
                            if !words.isEmpty {
                                Text(words)
                                    .font(Typeface.body(14, relativeTo: .subheadline))
                                    .foregroundStyle(Palette.ink3)
                            }
                        }
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        VStack(alignment: stacked ? .leading : .trailing, spacing: 2) {
                            Text(Format.money(rule.amountMinor, rule.currency))
                                .font(Typeface.body(17, .semibold))
                                .foregroundStyle(Palette.ink)
                            if rule.monthlyMinor != rule.amountMinor {
                                Text("\(Format.money(rule.monthlyMinor, rule.currency)) a month")
                                    .font(Typeface.body(13, relativeTo: .footnote))
                                    .foregroundStyle(Palette.ink3)
                            }
                        }
                        .monospacedDigit()
                        .lineLimit(1)
                        .fixedSize(horizontal: !stacked, vertical: false)
                    }
                }
                .opacity(rule.paused ? 0.6 : 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
        .contextMenu {
            if rule.mine {
                Button { onEdit(rule) } label: { Label("Edit", systemImage: "pencil") }
                if rule.paused {
                    Button { onAct("resume", rule) } label: { Label("Resume", systemImage: "play") }
                } else {
                    Button { onAct("pause", rule) } label: { Label("Pause", systemImage: "pause") }
                }
                Button(role: .destructive) { onEnd(rule) } label: { Label("End…", systemImage: "stop.circle") }
                Divider()
            }
            Button { onShow(charges(of: rule)) } label: { Label("Show Charges", systemImage: "list.bullet") }
            Button {
                UIPasteboard.general.string = "\(rule.itemName) · \(Format.money(rule.amountMinor, rule.currency)) · \(rule.cadence)"
                Haptics.tap()
            } label: { Label("Copy", systemImage: "doc.on.doc") }
        }
    }

    /// Monthly is the ordinary case and the date says it; any other rhythm is spelled
    /// out. The stub carries the date, so here it's only how soon, unless there's no stub.
    private func detail(_ rule: RecurringRule, dated: Bool) -> String {
        let plainMonthly = rule.freq == "monthly" && rule.interval == 1
        let when = rule.paused ? nil : rule.nextAt.flatMap { dated ? Self.due($0) : Self.soon($0) }
        return [when, plainMonthly && !rule.paused ? nil : rule.cadence,
                rule.bucketName.map { "from \($0)" }]
            .compactMap { $0 }.joined(separator: " · ")
    }

    /// "Tomorrow", "Jan 5 · in 9 days", then just the date.
    static func due(_ date: Date, now: Date = .now) -> String {
        let cal = Calendar.current
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: now), to: cal.startOfDay(for: date)).day ?? 0
        if days <= 0 { return "Due now" }
        if days == 1 { return "Tomorrow" }
        let far = days > 300
        let day = date.formatted(far ? .dateTime.month(.abbreviated).day().year() : .dateTime.month(.abbreviated).day())
        return days <= 14 ? "\(day) · in \(days) days" : day
    }

    /// "In 9 days", for what's close; the date alone says the rest.
    private static func soon(_ date: Date) -> String? {
        let cal = Calendar.current
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: .now), to: cal.startOfDay(for: date)).day ?? 0
        return days <= 0 ? "Due now" : days == 1 ? "Tomorrow" : days <= 14 ? "In \(days) days" : nil
    }

    // MARK: what it has cost

    private func charges(of rule: RecurringRule) -> LedgerFilter {
        LedgerFilter(title: rule.itemName, subtitle: "Charges",
                     items: [.init(name: "q", value: rule.itemName), .init(name: "recurring", value: "1")])
    }

    private func history(title: String, extra: [URLQueryItem] = []) -> LedgerFilter {
        LedgerFilter(title: title, subtitle: "Last 12 months",
                     items: [.init(name: "from", value: plan.chargedFrom), .init(name: "to", value: plan.chargedTo),
                             .init(name: "recurring", value: "1"), .init(name: "basis", value: "spend")] + extra)
    }

    private var charged: some View {
        Button { onShow(history(title: "Recurring charges")) } label: {
            HStack(spacing: 8) {
                Text("\(Text(Format.money(plan.chargedYearMinor, plan.currency)).fontWeight(.semibold).foregroundStyle(Palette.ink)) charged in the last 12 months")
                    .font(Typeface.body(15))
                    .monospacedDigit()
                    .foregroundStyle(Palette.ink3)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                Chevron()
            }
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
        .overlay(alignment: .top) { Rule() }
        .padding(.top, 8)
    }

    private var ended: some View {
        VStack(alignment: .leading, spacing: 0) {
            FoldRow(title: "\(plan.past.count) ended \(plan.past.count == 1 ? "charge" : "charges")", open: $showEnded)
            if showEnded {
                VStack(spacing: 10) {
                    ForEach(plan.past) { stubless($0) }
                }
                .padding(.top, 4)
            }
        }
    }

    /// An ended charge: what's left after its stub was torn off.
    private func stubless(_ rule: RecurringRule) -> some View {
        let n = rule.chargeCount ?? 0
        let cat = plan.categories.first { $0.id == rule.categoryKey }
        let stacked = typeSize.isAccessibilitySize
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 8))
        return Button { if rule.mine { onRestart(rule) } } label: {
            HStack(spacing: 12) {
                ServiceMark(label: rule.itemName, emoji: cat?.icon, size: 38).saturation(0).opacity(0.6)
                layout {
                VStack(alignment: .leading, spacing: 2) {
                    Text(rule.itemName).font(Typeface.body(17)).foregroundStyle(Palette.ink2)
                    Text(rule.endedAt.map { "Ended \(Format.day($0))" } ?? rule.cadence)
                        .font(Typeface.body(14, relativeTo: .subheadline))
                        .foregroundStyle(Palette.ink3)
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: stacked ? .leading : .trailing, spacing: 2) {
                    Text(Format.money(rule.lifetimeMinor ?? 0, rule.currency))
                        .font(Typeface.body(17))
                        .foregroundStyle(Palette.ink2)
                    Text("\(n) \(n == 1 ? "charge" : "charges")")
                        .font(Typeface.body(13, relativeTo: .footnote))
                        .foregroundStyle(Palette.ink3)
                }
                .monospacedDigit()
                }
            }
            .padding(.leading, 18)
            .padding(.trailing, 12)
            .padding(.vertical, 12)
            .background(TornOff().fill(Palette.surface).shadow(color: .black.opacity(0.09), radius: 5, y: 3))
            .padding(.leading, typeSize.isAccessibilitySize ? 0 : 36)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
        .contextMenu {
            if rule.mine {
                Button { onRestart(rule) } label: { Label("Start Again…", systemImage: "arrow.clockwise") }
            }
            Button { onShow(charges(of: rule)) } label: { Label("Show Charges", systemImage: "list.bullet") }
        }
    }
}

/// A line that opens to show what's been put away.
struct FoldRow: View {
    let title: String
    @Binding var open: Bool

    var body: some View {
        Button { withAnimation(.snappy(duration: 0.2)) { open.toggle() } } label: {
            HStack {
                Text(title).font(Typeface.body(16)).foregroundStyle(Palette.ink2)
                Spacer(minLength: 8)
                Image(systemName: "chevron.down")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Palette.ink4)
                    .rotationEffect(.degrees(open ? 180 : 0))
            }
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
        .overlay(alignment: .top) { Rule() }
        .sensoryFeedback(.selection, trigger: open)
        .accessibilityValue(open ? "Expanded" : "Collapsed")
    }
}
