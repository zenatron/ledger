import SwiftUI

/// Where it went: every category once, with what's left of its budget and how
/// it compares with the last window. Budgets nobody has touched fold away.
struct SpendingList: View {
    let activity: Activity
    /// "November": what the changes are measured against.
    let before: String
    let onOpen: (_ title: String, _ categoryId: String?) -> Void
    let onBudget: (BudgetSheet.Preset?) -> Void
    let onRemove: (Activity.Scheduled) -> Void

    @State private var showUntouched = false

    private struct Line: Identifiable {
        let id: String
        let categoryId: String?
        let name: String
        let icon: String?
        let color: String?
        let spent: Int
        let budget: Int?
        /// Against the same stretch of the last window; nil when there's nothing to compare.
        let change: Int?
    }

    private var lines: [Line] {
        let a = activity
        let then = Dictionary((a.fairComparison?.categories ?? []).map { ($0.categoryId ?? "none", $0.totalMinor) }, uniquingKeysWith: +)
        let caps = Dictionary(a.budgets.map { ($0.id, $0) }, uniquingKeysWith: { x, _ in x })
        let spent = a.categories.filter { $0.totalMinor != 0 || caps[$0.id] != nil }.map { c in
            Line(id: c.id, categoryId: c.categoryId, name: c.name, icon: c.icon, color: c.color, spent: c.totalMinor,
                 budget: caps[c.id]?.budgetMinor, change: then.isEmpty ? nil : c.totalMinor - (then[c.id] ?? 0))
        }
        let seen = Set(spent.map(\.id))
        let rest = a.budgets.filter { !seen.contains($0.id) }.map {
            Line(id: $0.id, categoryId: $0.categoryId, name: $0.name, icon: $0.icon, color: nil, spent: $0.actualMinor,
                 budget: $0.budgetMinor, change: nil)
        }
        return (spent + rest).sorted { $0.spent > $1.spent }
    }

    /// How much of the window has gone by, for the mark on each bar.
    private var elapsed: Double? {
        guard let i = activity.bars.firstIndex(where: \.today), activity.bars.count > 1 else { return nil }
        return Double(i + 1) / Double(activity.bars.count)
    }

    var body: some View {
        let lines = lines
        let used = lines.filter { $0.spent != 0 }
        let untouched = lines.filter { $0.spent == 0 && $0.budget != nil }
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                SectionTitle("Where it went")
                Spacer()
                if activity.showBudgets && activity.isOwner { budgetMenu }
            }
            .padding(.bottom, 14)

            if used.isEmpty {
                Text(activity.meta.nextQuery == nil ? "Nothing spent yet." : "Nothing spent.")
                    .font(Typeface.body(16))
                    .foregroundStyle(Palette.ink3)
                    .padding(.bottom, 10)
            } else {
                Ribbon(parts: used.map { .init(id: $0.id, color: Palette.tint($0.color), minor: $0.spent) }, height: 14)
                    .padding(.bottom, 8)
            }
            ForEach(used) { row($0) }

            if !untouched.isEmpty { folded(untouched) }
            ForEach(activity.scheduledBudgets) { scheduled($0) }

            if elapsed != nil, used.contains(where: { $0.budget != nil }) {
                Text("The notch on each bar is today. Spending past it is running ahead of the budget.")
                    .font(Typeface.body(13, relativeTo: .footnote))
                    .foregroundStyle(Palette.ink3)
                    .padding(.top, 10)
            }
        }
    }

    private var budgetMenu: some View {
        Menu {
            Button { onBudget(nil) } label: { Label("New Budget", systemImage: "plus") }
            if activity.budget != nil || !activity.budgets.isEmpty {
                Section("Change") {
                    if let b = activity.budget {
                        Button("Everything · \(Format.money(b.budgetMinor, activity.currency))") {
                            onBudget(.init(categoryId: "", amountMinor: b.budgetMinor))
                        }
                    }
                    ForEach(activity.budgets) { b in
                        Button("\([b.icon, b.name].compactMap { $0 }.joined(separator: " ")) · \(Format.money(b.budgetMinor, activity.currency))") {
                            onBudget(.init(categoryId: b.categoryId ?? "", amountMinor: b.budgetMinor))
                        }
                    }
                }
            }
        } label: { GlassMenuLabel("Budgets") }
        .buttonStyle(.glass)
        .accessibilityLabel("Budgets")
    }

    private func row(_ l: Line) -> some View {
        Button { onOpen(l.name, l.categoryId) } label: {
            HStack(alignment: .center, spacing: 14) {
                CategoryTile(emoji: l.icon, symbol: "tag", size: 44, tint: l.color.map { Palette.tint($0) })
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(l.name).font(Typeface.body(17, .medium)).foregroundStyle(Palette.ink)
                        Spacer(minLength: 8)
                        Text(Format.money(l.spent, activity.currency))
                            .font(Typeface.body(17, .semibold))
                            .monospacedDigit()
                            .foregroundStyle(Palette.ink)
                    }
                    if let cap = l.budget {
                        BudgetBar(share: Double(l.spent) / Double(max(cap, 1)), today: elapsed,
                                  color: l.spent > cap ? Palette.deny : Palette.tint(l.color))
                    }
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline) {
                            standing(l)
                            Spacer(minLength: 8)
                            change(l)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            standing(l)
                            change(l)
                        }
                    }
                    .font(Typeface.body(14, relativeTo: .subheadline))
                    .monospacedDigit()
                }
            }
            .padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
        .accessibilityElement(children: .combine)
        .contextMenu {
            Button { onOpen(l.name, l.categoryId) } label: { Label("Show Purchases", systemImage: "list.bullet") }
            if activity.isOwner, activity.showBudgets, let cap = l.budget {
                Button { onBudget(.init(categoryId: l.categoryId ?? "", amountMinor: cap)) } label: {
                    Label("Change Budget", systemImage: "slider.horizontal.3")
                }
            }
            Button {
                UIPasteboard.general.string = "\(l.name): \(Format.money(l.spent, activity.currency))"
                Haptics.tap()
            } label: { Label("Copy", systemImage: "doc.on.doc") }
        }
    }

    private func standing(_ l: Line) -> Text {
        guard let cap = l.budget else {
            let share = Double(l.spent) / Double(max(activity.totalMinor, 1)) * 100
            return Text("\(Format.pct(min(100, max(0, share)))) of spending").foregroundStyle(Palette.ink3)
        }
        return l.spent > cap
            ? Text("\(Format.money(l.spent - cap, activity.currency)) over").foregroundStyle(Palette.deny)
            : Text("\(Format.money(cap - l.spent, activity.currency)) left").foregroundStyle(Palette.ink3)
    }

    @ViewBuilder
    private func change(_ l: Line) -> some View {
        // Under a whole unit either way isn't a change worth a word.
        if let d = l.change, abs(d) >= 100 {
            Text("\(Format.whole(abs(d), activity.currency, grouped: true)) \(d > 0 ? "more" : "less") than \(before)")
                .foregroundStyle(Palette.ink3)
        }
    }

    private func folded(_ lines: [Line]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { withAnimation(.snappy(duration: 0.2)) { showUntouched.toggle() } } label: {
                HStack(spacing: 14) {
                    HStack(spacing: -8) {
                        ForEach(Array(lines.prefix(2).enumerated()), id: \.element.id) { i, l in
                            CategoryTile(emoji: l.icon, symbol: "tag", size: 30)
                                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Palette.paper))
                                .zIndex(Double(3 - i))
                        }
                    }
                    .frame(minWidth: 44, alignment: .leading)
                    Text("\(lines.count) \(lines.count == 1 ? "budget" : "budgets") untouched")
                        .font(Typeface.body(16))
                        .foregroundStyle(Palette.ink2)
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Palette.ink4)
                        .rotationEffect(.degrees(showUntouched ? 180 : 0))
                }
                .padding(.vertical, 11)
                .contentShape(Rectangle())
            }
            .buttonStyle(RowPressStyle())
            .accessibilityValue(showUntouched ? "Expanded" : "Collapsed")
            if showUntouched {
                ForEach(lines) { l in
                    let cap = l.budget ?? 0
                    Button {
                        if activity.isOwner { onBudget(.init(categoryId: l.categoryId ?? "", amountMinor: cap)) }
                    } label: {
                        HStack(spacing: 14) {
                            CategoryTile(emoji: l.icon, symbol: "tag", size: 30).frame(width: 44)
                            Text(l.name).font(Typeface.body(16)).foregroundStyle(Palette.ink)
                            Spacer(minLength: 8)
                            Text("\(Format.money(cap, activity.currency)) left")
                                .font(Typeface.body(15))
                                .monospacedDigit()
                                .foregroundStyle(Palette.ink3)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(RowPressStyle())
                    .accessibilityHint(activity.isOwner ? "Change this budget" : "")
                }
            }
        }
    }

    /// Hold to remove, the way iOS takes things off a list that isn't a List.
    private func scheduled(_ s: Activity.Scheduled) -> some View {
        HStack(spacing: 14) {
            CategoryTile(emoji: s.categoryIcon, symbol: "calendar", size: 30).frame(width: 44)
            Text("\(s.categoryName ?? "Everything") · \(s.period == "week" ? "weekly" : "monthly") from \(s.label)")
                .font(Typeface.body(15))
                .foregroundStyle(Palette.ink3)
            Spacer(minLength: 8)
            Text(Format.money(s.amountMinor, activity.currency))
                .font(Typeface.body(15))
                .monospacedDigit()
                .foregroundStyle(Palette.ink2)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .contextMenu {
            if activity.isOwner {
                Button(role: .destructive) { onRemove(s) } label: { Label("Remove", systemImage: "trash") }
            }
        }
        .accessibilityActions {
            if activity.isOwner { Button("Remove") { onRemove(s) } }
        }
    }
}

/// A budget filling up, notched where today falls.
private struct BudgetBar: View {
    let share: Double
    let today: Double?
    let color: Color

    var body: some View {
        GeometryReader { geo in
            Capsule().fill(Palette.surfaceHi)
            if share > 0 {
                Capsule().fill(color).frame(width: max(6, geo.size.width * min(1, share)))
            }
            if let today, today < 1 {
                Capsule().fill(Palette.ink)
                    .frame(width: 2, height: 12)
                    .offset(x: geo.size.width * today - 1, y: -3)
            }
        }
        .frame(height: 6)
        .padding(.vertical, 3)
        .accessibilityHidden(true)
    }
}

/// The shops the money went to, by their own icons.
struct ShopList: View {
    let activity: Activity
    let onShop: (Activity.Shop) -> Void
    let onPlace: (Activity.PlaceSlice) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Places stand in when nobody has named a shop.
            SectionTitle(activity.shops.isEmpty ? "Places" : "Shops").padding(.bottom, 6)
            if activity.shops.isEmpty {
                ForEach(activity.places) { p in
                    row(p.label, p.count, p.totalMinor, symbol: "mappin") { onPlace(p) }
                }
            } else {
                ForEach(activity.shops) { s in
                    row(s.name, s.count, s.totalMinor, symbol: "storefront") { onShop(s) }
                }
            }
        }
    }

    private func row(_ name: String, _ count: Int, _ minor: Int, symbol: String, open: @escaping () -> Void) -> some View {
        Button(action: open) {
            HStack(spacing: 14) {
                ServiceMark(label: name, symbol: symbol)
                VStack(alignment: .leading, spacing: 3) {
                    Text(name).font(Typeface.body(17, .medium)).foregroundStyle(Palette.ink)
                    Text(count == 1 ? "Once" : "\(count) times · about \(Format.whole(minor / max(count, 1), activity.currency, grouped: true)) each")
                        .font(Typeface.body(15))
                        .foregroundStyle(Palette.ink3)
                }
                Spacer(minLength: 8)
                Text(Format.money(minor, activity.currency))
                    .font(Typeface.body(17, .semibold))
                    .monospacedDigit()
                    .foregroundStyle(Palette.ink)
            }
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
        .accessibilityElement(children: .combine)
    }
}
