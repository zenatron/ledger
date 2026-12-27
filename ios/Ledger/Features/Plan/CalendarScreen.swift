import SwiftUI

/// A month of what's still to come: bills going out, income coming in,
/// buckets filling. The month is a loose ledger sheet on a pad: each day
/// carries the mark of what lands on it, and the pad turns to the next month.
/// The list below says what each one is, by date or by size.
struct CalendarScreen: View {
    let me: Me
    /// What the Plan tab already holds: categories and buckets lend the
    /// calendar their icons, and a new charge needs it for its form.
    var plan: PlanPage?
    var onChanged: () -> Void = {}

    @Environment(Session.self) private var session
    @Environment(\.ledgerAccent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var month: String?
    @State private var data: CalendarMonth?
    @State private var errorText: String?
    @State private var openDay: CalendarMonth.Day?
    @State private var dragX: CGFloat = 0
    @State private var forward = true
    @State private var composing = false
    @AppStorage("CalendarOrder") private var order = Order.date
    @ScaledMetric(relativeTo: .body) private var cellHeight: CGFloat = 48

    enum Order: String, CaseIterable {
        case date, amount, name
        var label: String {
            switch self {
            case .date: "By date"
            case .amount: "By amount"
            case .name: "By name"
            }
        }
    }

    private static let weekdays = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 0), count: 7)

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                if let d = data {
                    hero(d).padding(.top, 8)
                    pad(d).padding(.top, 24)
                    upcoming(d).padding(.top, 32)
                } else if let errorText {
                    Text(errorText)
                        .font(Typeface.body(16))
                        .foregroundStyle(Palette.ink3)
                        .padding(.top, 40)
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 80)
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 32)
        }
        .scrollEdgeEffectStyle(.soft, for: .top)
        .paperBackground()
        .navigationTitle("Scheduled")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if plan != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { composing = true } label: { Image(systemName: "plus") }
                        .accessibilityLabel("New recurring charge")
                }
            }
        }
        .task(id: month) { await load() }
        .onChange(of: Connectivity.shared.reconnects) { Task { await load() } }
        .refreshable { await load() }
        .sheet(item: $openDay) { day in
            if let d = data { DaySheet(day: day, data: d, plan: plan) }
        }
        .sheet(isPresented: $composing) {
            if let plan {
                RecurringSheet(me: me, plan: plan.recurring, mode: .create) {
                    onChanged()
                    Task { await load() }
                }
            }
        }
    }

    /// Direction first, so the page already on screen knows which way to leave.
    private func turn(to key: String?, forward: Bool) {
        Haptics.selection()
        self.forward = forward
        month = key
    }

    private func step(_ dir: Int) {
        guard let m = data?.month else { return }
        turn(to: dir < 0 ? m.prev : m.next, forward: dir > 0)
    }

    private func monthName(_ d: CalendarMonth) -> String {
        d.month.label.components(separatedBy: " ").first ?? d.month.label
    }

    private func ordinal(_ d: CalendarMonth) -> Int { d.month.y * 12 + d.month.m }

    private func isPast(_ day: Int, _ d: CalendarMonth) -> Bool {
        d.todayDay.map { day < $0 } ?? false
    }

    // MARK: hero

    private func hero(_ d: CalendarMonth) -> some View {
        // Only what's ahead: income that already arrived this month isn't "coming in".
        let ahead = d.days.filter { !isPast($0.day, d) }.reduce(0) { $0 + $1.inMinor }
        return VStack(spacing: 4) {
            SplitFigure(minor: d.month.outMinor, currency: d.currency)
            Text(d.isThisMonth ? "Still due in \(monthName(d))" : "Due in \(monthName(d))")
                .font(Typeface.body(17, .medium))
                .foregroundStyle(Palette.ink3)
            // Keeps its line when there's nothing to say, so the pad doesn't jump between months.
            Text("\(Text("+" + Format.money(ahead, d.currency)).foregroundStyle(Palette.approve)) coming in")
                .font(Typeface.body(15))
                .foregroundStyle(Palette.ink3)
                .monospacedDigit()
                .opacity(ahead > 0 ? 1 : 0)
                .accessibilityHidden(ahead == 0)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    // MARK: pad

    /// The sheets still under this one stay put; only the top one turns.
    private func pad(_ d: CalendarMonth) -> some View {
        ZStack(alignment: .top) {
            sheet(d)
                .id(ordinal(d))
                // An earlier month always lies on top, as on a real pad: going
                // forward lifts it off, going back lays it down again.
                .zIndex(-Double(ordinal(d)))
                .transition(reduceMotion ? .opacity : .asymmetric(
                    insertion: forward ? .underneath : .turning,
                    removal: forward ? .turning : .underneath))
        }
        .background { PadEdges() }
        .offset(x: dragX)
        .simultaneousGesture(
            DragGesture(minimumDistance: 24)
                .onChanged { v in
                    if abs(v.translation.width) > abs(v.translation.height) { dragX = v.translation.width / 6 }
                }
                .onEnded { v in
                    withAnimation(.snappy(duration: 0.24)) { dragX = 0 }
                    guard abs(v.translation.width) > 60, abs(v.translation.width) > abs(v.translation.height) * 1.5 else { return }
                    step(v.translation.width > 0 ? -1 : 1)
                }
        )
    }

    private func sheet(_ d: CalendarMonth) -> some View {
        VStack(spacing: 0) {
            PunchedHoles().padding(.top, 10)
            sheetHeader(d).padding(.top, 6)
            grid(d).padding(.top, 2)
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 12)
        .background {
            RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Palette.surface)
        }
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Palette.hairline))
    }

    private func sheetHeader(_ d: CalendarMonth) -> some View {
        HStack(spacing: 0) {
            Text("\(Text(monthName(d)).foregroundStyle(Palette.ink)) \(Text(verbatim: String(d.month.y)).foregroundStyle(Palette.ink3))")
                .font(Typeface.display(22, relativeTo: .title2))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            if !d.isThisMonth {
                Button { turn(to: nil, forward: ordinal(d) < Self.thisMonth) } label: {
                    Text("Today")
                        .font(Typeface.body(15, .semibold))
                        .foregroundStyle(Palette.ink)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 32)
                        .background(Capsule().fill(Palette.surface2))
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
            }
            stepButton("chevron.left", "Previous month", -1)
            stepButton("chevron.right", "Next month", 1)
        }
        .buttonStyle(.plain)
        .padding(.leading, 10)
    }

    private static var thisMonth: Int {
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month], from: .now)
        return (c.year ?? 0) * 12 + (c.month ?? 0)
    }

    private func stepButton(_ symbol: String, _ label: String, _ dir: Int) -> some View {
        Button { step(dir) } label: {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Palette.ink2)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(label)
    }

    /// Always six weeks, filled out with the neighbouring months' days, so the
    /// sheet keeps its size as the months turn.
    private func grid(_ d: CalendarMonth) -> some View {
        let before = Self.length(year: d.month.y, month: d.month.m - 1)
        let trailing = max(0, 42 - d.month.leadingBlanks - d.days.count)
        return LazyVGrid(columns: columns, spacing: 0) {
            ForEach(Self.weekdays, id: \.self) { name in
                Text(name)
                    .font(Typeface.body(12, .medium, relativeTo: .caption))
                    .foregroundStyle(Palette.ink3)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .padding(.bottom, 6)
                    .accessibilityHidden(true)
            }
            // Every cell in one grid needs its own identity: plain Ints here
            // collided with the day numbers and hid the first week.
            ForEach((0..<d.month.leadingBlanks).map { "b\($0)" }, id: \.self) { key in
                outside(before - d.month.leadingBlanks + 1 + Int(key.dropFirst())!)
            }
            ForEach(d.days, id: \.gridKey) { day in dayCell(day, d) }
            ForEach((0..<trailing).map { "a\($0)" }, id: \.self) { key in
                outside(1 + Int(key.dropFirst())!)
            }
        }
    }

    private static func length(year: Int, month: Int) -> Int {
        let cal = Calendar(identifier: .gregorian)
        guard let date = cal.date(from: DateComponents(year: year, month: month, day: 1)) else { return 31 }
        return cal.range(of: .day, in: .month, for: date)?.count ?? 31
    }

    private func outside(_ n: Int) -> some View {
        Text("\(n)")
            .font(Typeface.body(16))
            .monospacedDigit()
            .foregroundStyle(Palette.ink4.opacity(0.5))
            .frame(maxWidth: .infinity, minHeight: cellHeight)
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private func dayCell(_ day: CalendarMonth.Day, _ d: CalendarMonth) -> some View {
        let isToday = d.todayDay == day.day
        let past = isPast(day.day, d)
        if day.entries.isEmpty {
            Text("\(day.day)")
                .font(Typeface.body(16, isToday ? .bold : .medium))
                .monospacedDigit()
                .foregroundStyle(isToday ? accent : past ? Palette.ink4 : Palette.ink)
                .frame(maxWidth: .infinity, minHeight: cellHeight)
                .background { if isToday { Circle().strokeBorder(accent, lineWidth: 1.5).frame(width: 38, height: 38) } }
                .accessibilityLabel("\(monthName(d)) \(day.day)\(isToday ? ", today" : "")")
        } else {
            Button {
                Haptics.tap()
                openDay = day
            } label: {
                DayMarks(entries: day.ranked, plan: plan)
                    .overlay(alignment: .bottomTrailing) {
                        Text("\(day.day)")
                            .font(Typeface.body(11, .bold, relativeTo: .caption2))
                            .monospacedDigit()
                            .foregroundStyle(isToday ? Palette.paper : Palette.ink)
                            .padding(.horizontal, 4)
                            .frame(minWidth: 18, minHeight: 18)
                            .background(Capsule().fill(isToday ? accent : Palette.surface))
                            .overlay(Capsule().strokeBorder(Palette.hairline))
                            .offset(x: 7, y: 5)
                            // A corner badge: past this it would cover the mark. The list below says the date in full size.
                            .dynamicTypeSize(...DynamicTypeSize.xLarge)
                    }
                    .opacity(past ? 0.45 : 1)
                    .frame(maxWidth: .infinity, minHeight: cellHeight)
                    .contentShape(Rectangle())
            }
            .buttonStyle(RowPressStyle())
            .accessibilityLabel(dayLabel(day, d))
        }
    }

    private func dayLabel(_ day: CalendarMonth.Day, _ d: CalendarMonth) -> String {
        var parts = ["\(monthName(d)) \(day.day)"]
        if d.todayDay == day.day { parts.append("today") }
        parts += day.ranked.map(\.label)
        if day.inMinor > 0 { parts.append("\(Format.money(day.inMinor, d.currency)) in") }
        if day.outMinor > 0 { parts.append("\(Format.money(day.outMinor, d.currency)) out") }
        return parts.joined(separator: ", ")
    }

    // MARK: upcoming

    private struct Item: Identifiable {
        let id: String
        let day: CalendarMonth.Day
        let entry: CalendarMonth.Entry
    }

    private func items(_ d: CalendarMonth) -> [Item] {
        let all = d.days.filter { !isPast($0.day, d) }.flatMap { day in
            day.ranked.enumerated().map { i, e in Item(id: "\(day.day)-\(i)-\(e.sourceId)", day: day, entry: e) }
        }
        return switch order {
        case .date: all
        case .amount: all.sorted { $0.entry.amountMinor > $1.entry.amountMinor }
        case .name: all.sorted { $0.entry.label.localizedCaseInsensitiveCompare($1.entry.label) == .orderedAscending }
        }
    }

    @ViewBuilder
    private func upcoming(_ d: CalendarMonth) -> some View {
        let items = items(d)
        if items.isEmpty {
            VStack(spacing: 14) {
                Text(d.isThisMonth ? "Nothing else scheduled this month." : "Nothing scheduled in \(monthName(d)).")
                    .font(Typeface.body(16))
                    .foregroundStyle(Palette.ink3)
                if d.isThisMonth {
                    Button { step(1) } label: {
                        Text("See Next Month").font(Typeface.body(15, .semibold)).foregroundStyle(Palette.ink)
                            .padding(.horizontal, 6)
                    }
                    .buttonStyle(.glass)
                }
            }
            .frame(maxWidth: .infinity)
        } else {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Upcoming")
                        .font(Typeface.display(24, relativeTo: .title2))
                        .foregroundStyle(Palette.ink)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    orderMenu
                }
                VStack(spacing: 0) {
                    ForEach(items) { item in
                        Button { openDay = item.day } label: {
                            EntryLine(entry: item.entry, currency: d.currency, plan: plan, when: when(item.day.day, d))
                                .padding(.vertical, 11)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(RowPressStyle())
                    }
                }
                if items.contains(where: \.entry.estimate) {
                    Text("Dotted figures are estimates: what those bills cost last time.")
                        .font(Typeface.body(12))
                        .foregroundStyle(Palette.ink3)
                        .padding(.top, 6)
                }
            }
        }
    }

    private var orderMenu: some View {
        Menu {
            Picker("Order", selection: $order.animation(.snappy(duration: 0.24))) {
                ForEach(Order.allCases, id: \.self) { Text($0.label).tag($0) }
            }
        } label: {
            HStack(spacing: 6) {
                Text(order.label)
                Image(systemName: "chevron.down").font(.system(size: 12, weight: .bold))
            }
            .font(Typeface.body(15, .semibold))
            .foregroundStyle(Palette.ink)
            .padding(.horizontal, 4)
            .frame(minHeight: 28)
        }
        .buttonStyle(.glass)
        .sensoryFeedback(.selection, trigger: order)
        .accessibilityLabel("Order, \(order.label)")
    }

    private func when(_ n: Int, _ d: CalendarMonth) -> String {
        if let today = d.todayDay {
            if n == today { return "Today" }
            if n == today + 1 { return "Tomorrow" }
        }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let date = cal.date(from: DateComponents(year: d.month.y, month: d.month.m, day: n)) ?? .now
        return date.formatted(Date.FormatStyle(timeZone: cal.timeZone).weekday(.wide).month(.abbreviated).day())
    }

    private func load() async {
        guard let api = session.api else { return }
        do {
            let next: CalendarMonth = try await api.get("calendar", query: month.map { [.init(name: "m", value: $0)] } ?? [])
            withAnimation(.easeOut(duration: 0.32)) { data = next }
            errorText = nil
        } catch is CancellationError {
        } catch {
            session.handle(error)
            errorText = error.localizedDescription
        }
    }
}

// MARK: the pad

/// The row of holes a loose ledger sheet is punched with; the paper shows through.
private struct PunchedHoles: View {
    var body: some View {
        HStack(spacing: 0) {
            ForEach(0..<12, id: \.self) { _ in
                Circle()
                    .fill(Palette.paper.shadow(.inner(color: .black.opacity(0.28), radius: 1.5, y: 1)))
                    .frame(width: 9, height: 9)
                    .frame(maxWidth: .infinity)
            }
        }
        .accessibilityHidden(true)
    }
}

/// The edges of the sheets underneath, showing below the top one.
private struct PadEdges: View {
    var body: some View {
        ZStack {
            ForEach([2, 1, 0], id: \.self) { i in
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(Palette.surface)
                    .strokeBorder(Palette.hairline)
                    .padding(.horizontal, CGFloat(i) * 5)
                    .offset(y: CGFloat(i) * 5)
            }
        }
        .compositingGroup()
        .shadow(color: .black.opacity(0.07), radius: 16, y: 10)
        .accessibilityHidden(true)
    }
}

/// A sheet hinged at its punched edge. Animated by angle, so it stays opaque
/// until it's edge-on: fading along the way would show both months at once.
nonisolated private struct Hinge: ViewModifier, Animatable {
    var degrees: Double
    nonisolated var animatableData: Double {
        get { degrees }
        set { degrees = newValue }
    }
    @MainActor func body(content: Content) -> some View {
        content
            .rotation3DEffect(.degrees(degrees), axis: (x: 1, y: 0, z: 0), anchor: .top, perspective: 0.35)
            .opacity(degrees > 80 ? 0 : 1)
    }
}

private extension AnyTransition {
    static var turning: AnyTransition { .modifier(active: Hinge(degrees: 88), identity: Hinge(degrees: 0)) }
    /// Stays where it is while the other sheet turns over it.
    static var underneath: AnyTransition { .modifier(active: Hinge(degrees: 0.01), identity: Hinge(degrees: 0)) }
}

/// What lands on a day: its biggest entry's mark, with the next one peeking out behind.
private struct DayMarks: View {
    let entries: [CalendarMonth.Entry]
    let plan: PlanPage?

    var body: some View {
        ZStack {
            if entries.count > 1 {
                EntryMark(entry: entries[1], plan: plan, size: 30)
                    .rotationEffect(.degrees(-8))
                    .offset(x: -7, y: -4)
            }
            if let first = entries.first {
                EntryMark(entry: first, plan: plan, size: 34)
            }
        }
    }
}

/// The mark for anything scheduled. Bills wear the service's own; the rest
/// borrow the icon their category or bucket has elsewhere in the app.
struct EntryMark: View {
    let entry: CalendarMonth.Entry
    let plan: PlanPage?
    var size: CGFloat = 44

    var body: some View {
        switch entry.kind {
        case "income":
            tile(symbol: "arrow.up.right", tint: Palette.approve)
        case "saving":
            let bucket = plan?.buckets.buckets.first { $0.id == entry.sourceId }
            tile(emoji: bucket?.icon, symbol: "wallet.bifold", tint: bucket?.color.map { Palette.tint($0) } ?? Palette.seal)
        case "decision":
            tile(symbol: "moon.zzz", tint: Palette.pending)
        default:
            let rule = plan?.recurring.rules.first { $0.id == entry.sourceId }
            let cat = plan?.recurring.categories.first { $0.id == rule?.categoryKey }
            ServiceMark(label: entry.label, emoji: cat?.icon, tint: cat.map { Palette.tint($0.color) }, size: size)
        }
    }

    private func tile(emoji: String? = nil, symbol: String, tint: Color) -> some View {
        CategoryTile(emoji: emoji, symbol: symbol, size: size, tint: tint, symbolColor: tint)
            .background(RoundedRectangle(cornerRadius: size * 0.3, style: .continuous).fill(Palette.surface))
    }
}

/// One scheduled thing: what, what kind, how much. Estimates are underlined dotted.
struct EntryLine: View {
    let entry: CalendarMonth.Entry
    let currency: String
    var plan: PlanPage?
    /// The day it lands on, when the line stands outside its day.
    var when: String?

    var body: some View {
        HStack(spacing: 14) {
            EntryMark(entry: entry, plan: plan)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.label)
                    .font(Typeface.body(17, .medium))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                detail
                    .font(Typeface.body(14))
                    .foregroundStyle(Palette.ink3)
            }
            Spacer(minLength: 8)
            Text((entry.direction == "in" ? "+" : "") + Format.money(entry.amountMinor, currency))
                .font(Typeface.body(17, entry.direction == "none" ? .regular : .semibold))
                .monospacedDigit()
                .foregroundStyle(entry.direction == "in" ? Palette.approve : entry.direction == "none" ? Palette.ink3 : Palette.ink)
                .underline(entry.estimate, pattern: .dot, color: Palette.ink3)
        }
    }

    /// Under a date, a plain bill goes without saying; anything else is named.
    private var detail: Text {
        let kind = Text(kindLabel).foregroundStyle(kindColor)
        guard let when else { return kind }
        return entry.kind == "bill" ? Text(when) : Text("\(when) · \(kind)")
    }

    private var kindLabel: String {
        let base = switch entry.kind {
        case "income": "Expected in"
        case "saving": "Set aside"
        case "decision": "Comes back to decide"
        default: "Bill"
        }
        return entry.estimate ? "\(base) · estimated" : base
    }

    private var kindColor: Color {
        switch entry.kind {
        case "income": Palette.approve
        case "saving": Palette.seal
        case "decision": Palette.pending
        default: Palette.ink2
        }
    }
}

/// A tapped day, as a half sheet.
private struct DaySheet: View {
    let day: CalendarMonth.Day
    let data: CalendarMonth
    let plan: PlanPage?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(Array(day.ranked.enumerated()), id: \.offset) { i, e in
                        if i > 0 { Rule() }
                        EntryLine(entry: e, currency: data.currency, plan: plan)
                    }
                }
                .padding(20)
            }
            .paperBackground()
            .navigationTitle("\(data.month.label.components(separatedBy: " ").first ?? "") \(day.day)")
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.medium, .large])
        .presentationBackground(Palette.paper)
    }
}

private extension CalendarMonth.Day {
    var gridKey: String { "d\(day)" }

    /// Money going out first, largest first: the day's mark is its biggest bill.
    var ranked: [CalendarMonth.Entry] {
        entries.sorted {
            ($0.direction == "out" ? 0 : 1, -$0.amountMinor, $0.label) < ($1.direction == "out" ? 0 : 1, -$1.amountMinor, $1.label)
        }
    }
}
