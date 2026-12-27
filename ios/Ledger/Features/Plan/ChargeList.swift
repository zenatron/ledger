import SwiftUI

/// Everything charged on a schedule, soonest first: what it is, when it's
/// next due, and what it costs. Ordered by date, size or category.
struct ChargeList: View {
    let plan: RecurringPlan
    let onAdd: () -> Void
    let onEdit: (RecurringRule) -> Void
    let onRestart: (RecurringRule) -> Void
    let onAct: (_ action: String, RecurringRule) -> Void
    let onEnd: (RecurringRule) -> Void
    let onShow: (LedgerFilter) -> Void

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
            HStack {
                SectionTitle("Charges")
                Spacer()
                if plan.rules.count > 1 { orderMenu }
            }
            if plan.rules.isEmpty && plan.past.isEmpty {
                Text("Rent, subscriptions and bills that repeat, charged to the ledger on schedule.")
                    .font(Typeface.body(16))
                    .foregroundStyle(Palette.ink3)
                    .padding(.top, 8)
                Button("Add a Charge", action: onAdd)
                    .font(Typeface.body(15, .semibold))
                    .foregroundStyle(Palette.ink)
                    .buttonStyle(.glass)
                    .padding(.top, 14)
            } else {
                Text("\(Text(Format.money(plan.monthlyTotalMinor, plan.currency)).fontWeight(.semibold).foregroundStyle(Palette.ink)) a month · \(Format.money(plan.yearlyTotalMinor, plan.currency)) a year")
                    .font(Typeface.body(16))
                    .monospacedDigit()
                    .foregroundStyle(Palette.ink3)
                    .padding(.top, 4)
                    .padding(.bottom, 10)

                if order == .category {
                    byCategory
                } else {
                    ForEach(active) { row($0) }
                }
                ForEach(paused) { row($0) }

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
                    .padding(.bottom, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(RowPressStyle())
                .accessibilityHint("Show the last 12 months")
                ForEach(active.filter { $0.categoryKey == c.key }) { row($0) }
            }
        }
    }

    // MARK: rows

    private func row(_ rule: RecurringRule) -> some View {
        let cat = plan.categories.first { $0.id == rule.categoryKey }
        return Button { if rule.mine { onEdit(rule) } } label: {
            HStack(spacing: 14) {
                ServiceMark(label: rule.itemName, emoji: cat?.icon, tint: cat.map { Palette.tint($0.color) })
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(rule.itemName)
                            .font(Typeface.body(17, .medium))
                            .foregroundStyle(Palette.ink)
                        if rule.paused { StateChip(text: "Paused") }
                        if rule.awaitingCount > 0 { StateChip(text: "To confirm", color: Palette.pending, filled: true) }
                    }
                    Text(detail(rule))
                        .font(Typeface.body(15))
                        .foregroundStyle(Palette.ink3)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 3) {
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
            }
            .padding(.vertical, 11)
            .opacity(rule.paused ? 0.6 : 1)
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

    /// Monthly is the ordinary case and the date says it; any other rhythm is spelled out.
    private func detail(_ rule: RecurringRule) -> String {
        let plainMonthly = rule.freq == "monthly" && rule.interval == 1
        return [rule.paused ? nil : rule.nextAt.map { Self.due($0) }, plainMonthly && !rule.paused ? nil : rule.cadence,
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
                ForEach(plan.past) { rule in
                    let n = rule.chargeCount ?? 0
                    let cat = plan.categories.first { $0.id == rule.categoryKey }
                    Button { if rule.mine { onRestart(rule) } } label: {
                        HStack(spacing: 14) {
                            ServiceMark(label: rule.itemName, emoji: cat?.icon).saturation(0).opacity(0.7)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(rule.itemName).font(Typeface.body(17)).foregroundStyle(Palette.ink2)
                                Text(rule.endedAt.map { "Ended \(Format.day($0))" } ?? rule.cadence)
                                    .font(Typeface.body(15))
                                    .foregroundStyle(Palette.ink3)
                            }
                            Spacer(minLength: 8)
                            VStack(alignment: .trailing, spacing: 3) {
                                Text(Format.money(rule.lifetimeMinor ?? 0, rule.currency))
                                    .font(Typeface.body(17))
                                    .foregroundStyle(Palette.ink2)
                                Text("\(n) \(n == 1 ? "charge" : "charges")")
                                    .font(Typeface.body(13, relativeTo: .footnote))
                                    .foregroundStyle(Palette.ink3)
                            }
                            .monospacedDigit()
                        }
                        .padding(.vertical, 11)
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
