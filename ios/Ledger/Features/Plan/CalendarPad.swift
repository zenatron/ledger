import SwiftUI

/// A month of what's still to come: bills going out, income coming in,
/// buckets filling. The month is a loose ledger sheet on a pad: each day
/// carries the mark of what lands on it, and the pad turns to the next month.
struct CalendarPad: View {
    /// What the Plan tab already holds: categories and buckets lend the
    /// calendar their icons.
    var plan: PlanPage?
    /// Goes up when something on the page changed, so the pad is redrawn too.
    var refresh = 0

    @Environment(Session.self) private var session
    @Environment(\.ledgerAccent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var month: String?
    @State private var data: CalendarMonth?
    @State private var errorText: String?
    @State private var openDay: CalendarMonth.Day?
    @State private var dragX: CGFloat = 0
    @State private var forward = true
    @State private var opened = false
    /// The month the pad opened itself on, when this one had nothing left in it.
    @State private var openedOn: String?
    @ScaledMetric(relativeTo: .body) private var cellHeight: CGFloat = 48

    private static let weekdays = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 0), count: 7)

    private struct Request: Hashable {
        let month: String?
        let refresh: Int
    }

    var body: some View {
        VStack(spacing: 0) {
            if let d = data {
                hero(d)
                pad(d).padding(.top, 36)
            } else if let errorText {
                Text(errorText)
                    .font(Typeface.body(16))
                    .foregroundStyle(Palette.ink3)
                    .padding(.vertical, 40)
            } else {
                // Roughly the pad's own height, so the page below doesn't jump when it lands.
                ProgressView().frame(maxWidth: .infinity, minHeight: 520)
            }
        }
        .task(id: Request(month: month, refresh: refresh)) { await load() }
        .onChange(of: Connectivity.shared.reconnects) { Task { await load() } }
        .sheet(item: $openDay) { day in
            if let d = data { DaySheet(day: day, data: d, plan: plan) }
        }
    }

    /// Direction first, so the page already on screen knows which way to leave.
    private func turn(to key: String?, forward: Bool) {
        Haptics.selection()
        self.forward = forward
        month = key
    }

    /// Counted from the month last asked for, not the one on screen, so two quick
    /// turns go two months.
    private func step(_ dir: Int) {
        guard let d = data else { return }
        let asked = month.map { $0.split(separator: "-").compactMap { Int($0) } }.map { $0[0] * 12 + $0[1] }
        turn(to: Self.key((asked ?? ordinal(d)) + dir), forward: dir > 0)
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
                // Its digits roll, which Reduce Motion asks them not to.
                .transaction { if reduceMotion { $0.animation = nil } }
            Text(d.isThisMonth ? "Still due in \(monthName(d))" : "Due in \(monthName(d))")
                .font(Typeface.body(17, .medium))
                .foregroundStyle(Palette.ink3)
                // Words change at once: fading prints the two months over each other.
                .transaction { $0.animation = nil }
            // Keeps its line when there's nothing to say, so the pad doesn't jump between months.
            Text("\(Text("+" + Format.money(ahead, d.currency)).foregroundStyle(Palette.approve)) coming in")
                .font(Typeface.body(15))
                .foregroundStyle(Palette.ink3)
                .monospacedDigit()
                .opacity(ahead > 0 ? 1 : 0)
                .transaction { $0.animation = nil }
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
        // The buttons that work, unseen over the ones printed on the sheet: a sheet
        // mid-turn takes no taps, and a second quick tap must not be lost.
        .overlay(alignment: .top) {
            sheetHeader(d, live: true)
                .padding(.horizontal, 10)
                .padding(.top, 29)
        }
        // The rings stay put; the sheets turn beneath them.
        .overlay(alignment: .top) { PadRings() }
        .overlay(alignment: .bottomTrailing) {
            Button { step(1) } label: {
                DogEar().frame(width: 30, height: 30).frame(width: 44, height: 44, alignment: .bottomTrailing).contentShape(Rectangle())
            }
            .buttonStyle(RowPressStyle())
            // "Next month" above says it already.
            .accessibilityHidden(true)
        }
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
            PunchedHoles().padding(.top, 8)
            sheetHeader(d, live: false).padding(.top, 10)
            grid(d).padding(.top, 2)
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 12)
        .background {
            PadPage().fill(Palette.surface)
        }
        .overlay(PadPage().stroke(Palette.hairline))
    }

    /// Drawn twice in the same place: printed on the sheet, and `live` and unseen above it.
    private func sheetHeader(_ d: CalendarMonth, live: Bool) -> some View {
        // Large type gives the month its own line, above the buttons.
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
            : AnyLayout(HStackLayout(spacing: 0))
        return layout {
            Text("\(Text(monthName(d)).foregroundStyle(Palette.ink)) \(Text(verbatim: String(d.month.y)).foregroundStyle(Palette.ink3))")
                .font(Typeface.display(22, relativeTo: .title2))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .accessibilityAddTraits(.isHeader)
                .accessibilityHidden(live)
            HStack(spacing: 0) {
            Spacer(minLength: 8)
            if !d.isThisMonth {
                Button { turn(to: Self.key(Self.thisMonth), forward: ordinal(d) < Self.thisMonth) } label: {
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
            .accessibilityHidden(!live)
        }
        .buttonStyle(.plain)
        .padding(.leading, 10)
        // Clear, not transparent: a fully transparent view stops taking taps.
        .colorMultiply(live ? .clear : .white)
        .allowsHitTesting(live)
    }

    private static var thisMonth: Int {
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month], from: .now)
        return (c.year ?? 0) * 12 + (c.month ?? 0)
    }

    /// "YYYY-MM" for a count of months, `y * 12 + m`.
    private static func key(_ ordinal: Int) -> String {
        String(format: "%04d-%02d", (ordinal - 1) / 12, (ordinal - 1) % 12 + 1)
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
                .background { if isToday { PenCircle().stroke(accent, style: StrokeStyle(lineWidth: 2, lineCap: .round)).frame(width: 40, height: 36) } }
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
            .buttonStyle(DayPressStyle())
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

    private func load() async {
        guard let api = session.api else { return }
        do {
            var next: CalendarMonth = try await api.get("calendar", query: (month ?? openedOn).map { [.init(name: "m", value: $0)] } ?? [])
            // A month with nothing left in it has nothing to say: open on the next one.
            if !opened, month == nil, next.isThisMonth, !next.days.contains(where: { !isPast($0.day, next) && !$0.entries.isEmpty }),
               let following: CalendarMonth = try? await api.get("calendar", query: [.init(name: "m", value: next.month.next)]) {
                openedOn = next.month.next
                next = following
            }
            opened = true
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

/// A desk calendar's sheet: square where it's bound, round at the foot.
private nonisolated struct PadPage: Shape {
    func path(in r: CGRect) -> Path {
        UnevenRoundedRectangle(topLeadingRadius: 8, bottomLeadingRadius: 20, bottomTrailingRadius: 20,
                               topTrailingRadius: 8, style: .continuous).path(in: r)
    }
}

/// Wire loops through the sheet's holes (`scripts/render/plan.py`), one a hole.
private struct PadRings: View {
    var body: some View {
        HStack(spacing: 0) {
            ForEach(0..<PunchedHoles.count, id: \.self) { _ in
                Image("ring")
                    .resizable()
                    .frame(width: 19, height: 32.3)
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, 10)
        .shadow(color: .black.opacity(0.22), radius: 1.5, x: 1, y: 1.5)
        .offset(y: -15.5)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The corner of the sheet, lifted: there's another under it.
private struct DogEar: View {
    var body: some View {
        ZStack {
            // What shows where the corner was: the page below, in its own shade.
            Corner(under: true).fill(Palette.surface2)
            Corner(under: false)
                .fill(LinearGradient(colors: [Palette.surface, Palette.surfaceHi], startPoint: .topLeading, endPoint: .center))
                .shadow(color: .black.opacity(0.18), radius: 3, x: -1, y: -1)
        }
    }

    private nonisolated struct Corner: Shape {
        let under: Bool
        func path(in r: CGRect) -> Path {
            Path { p in
                p.move(to: CGPoint(x: r.maxX, y: r.minY))
                if under {
                    p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - 12))
                    p.addQuadCurve(to: CGPoint(x: r.maxX - 12, y: r.maxY), control: CGPoint(x: r.maxX, y: r.maxY))
                    p.addLine(to: CGPoint(x: r.minX, y: r.maxY))
                } else {
                    p.addQuadCurve(to: CGPoint(x: r.minX, y: r.maxY), control: CGPoint(x: r.minX + 2, y: r.minY + 4))
                }
                p.closeSubpath()
            }
        }
    }
}

/// Today, ringed by hand: not quite a circle, and the ends don't meet.
private nonisolated struct PenCircle: Shape {
    func path(in r: CGRect) -> Path {
        Path { p in
            for i in 0...60 {
                let t = Double(i) / 60
                let a = -2.2 + t * 2 * .pi * 1.08
                let k = 1 - 0.07 * t + 0.03 * sin(a * 2)
                let at = CGPoint(x: r.midX + r.width / 2 * k * cos(a), y: r.midY + r.height / 2 * k * sin(a))
                if i == 0 { p.move(to: at) } else { p.addLine(to: at) }
            }
        }
    }
}

/// A day goes down under the finger like a key.
private struct DayPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.88 : 1)
            .offset(y: configuration.isPressed ? 2 : 0)
            .shadow(color: .black.opacity(configuration.isPressed ? 0 : 0.14), radius: 2.5, y: 2.5)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}

/// The row of holes a loose ledger sheet is punched with; the paper shows through.
private struct PunchedHoles: View {
    static let count = 9

    var body: some View {
        HStack(spacing: 0) {
            ForEach(0..<Self.count, id: \.self) { _ in
                Circle()
                    .fill(Palette.paper.shadow(.inner(color: .black.opacity(0.4), radius: 1.5, y: 1)))
                    .frame(width: 11, height: 11)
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
            ForEach([3, 2, 1], id: \.self) { i in
                PadPage()
                    .fill(Palette.surface)
                    .stroke(Palette.hairlineStrong, lineWidth: 0.7)
                    .padding(.horizontal, CGFloat(i) * 3)
                    .offset(y: CGFloat(i) * 4)
            }
        }
        .compositingGroup()
        .shadow(color: .black.opacity(0.1), radius: 14, y: 10)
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
            // It catches less light as it lifts.
            .brightness(-0.12 * min(1, max(0, degrees) / 90))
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
            // Pay day is a coin.
            Image("coin").resizable().scaledToFit().frame(width: size, height: size).accessibilityHidden(true)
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
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // Large type puts the amount under the name, so neither is broken up.
        let stacked = typeSize.isAccessibilitySize
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 8))
        HStack(spacing: 14) {
            EntryMark(entry: entry, plan: plan)
            layout {
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.label)
                        .font(Typeface.body(17, .medium))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(stacked ? nil : 1)
                    Text(kindLabel)
                        .font(Typeface.body(14))
                        .foregroundStyle(kindColor)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text((entry.direction == "in" ? "+" : "") + Format.money(entry.amountMinor, currency))
                    .font(Typeface.body(17, entry.direction == "none" ? .regular : .semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .foregroundStyle(entry.direction == "in" ? Palette.approve : entry.direction == "none" ? Palette.ink3 : Palette.ink)
                    .underline(entry.estimate, pattern: .dot, color: Palette.ink3)
            }
        }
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
