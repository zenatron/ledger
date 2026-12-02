import Charts
import SwiftUI

/// Where the money went, for one window. The web's Activity page, with the
/// iPhone's affordances: a native period control, swipe the hero to step
/// through time, scrub the bars, hold any row for more.
struct ActivityScreen: View {
    let me: Me

    @Environment(Session.self) private var session
    @Environment(\.ledgerAccent) private var accent
    @State private var kind = "month"
    @State private var query = PeriodQuery.current("month")
    @State private var activity: Activity?
    @State private var errorText: String?
    @State private var path = NavigationPath()
    @State private var selectedBar: String?
    @State private var dragX: CGFloat = 0

    private static let kinds = [("day", "Day"), ("week", "Week"), ("month", "Month"), ("year", "Year")]

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Picker("Period", selection: $kind) {
                        ForEach(Self.kinds, id: \.0) { Text($0.1).tag($0.0) }
                    }
                    .pickerStyle(.segmented)
                    .padding(.top, 4)

                    stepper.padding(.top, 14)

                    if let a = activity {
                        hero(a).padding(.top, 14)
                        netPosition(a).padding(.top, 28)
                        if !a.categories.isEmpty { categories(a).padding(.top, 28) }
                        if !a.budgets.isEmpty { budgets(a).padding(.top, 28) }
                        if a.members.count > 1 { members(a).padding(.top, 28) }
                        if a.hasPlaces { places(a).padding(.top, 28) }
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
            .paperBackground()
            .navigationTitle("Activity")
            .navigationSubtitle(me.workspace.name)
            .refreshable { await load() }
            .task(id: query) { await load() }
            .onChange(of: Connectivity.shared.reconnects) { Task { await load() } }
            .onChange(of: kind) { _, k in
                Haptics.selection()
                query = .current(k)
            }
            .sensoryFeedback(.selection, trigger: selectedBar)
            .navigationDestination(for: LedgerFilter.self) { f in
                FilteredLedgerScreen(filter: f, me: me) { path.append($0) }
            }
            .navigationDestination(for: PurchaseItem.self) { item in
                PurchaseDetailScreen(id: item.id, initial: item, me: me)
            }
            .navigationDestination(for: PurchaseRef.self) { ref in
                PurchaseDetailScreen(id: ref.id, me: me)
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { HarmonyButton() }
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        path.append(StatementRoute(month: activity?.meta.rangeFrom.prefix(7).description))
                    } label: { Image(systemName: "doc.text") }
                    .accessibilityLabel("Monthly statement")
                }
            }
            #if DEBUG
            .onAppear {
                if UserDefaults.standard.string(forKey: "LedgerActivity") == "statement", path.isEmpty {
                    path.append(StatementRoute(month: nil))
                }
            }
            #endif
            .navigationDestination(for: StatementRoute.self) { route in
                StatementScreen(me: me, month: route.month, onShow: { path.append($0) }, onOpen: { path.append($0) })
            }
            .navigationDestination(for: MapRoute.self) { route in
                SpendingMapScreen(me: me, query: route.query) { path.append($0) }
            }
        }
    }

    // MARK: period

    private var stepper: some View {
        HStack {
            Button { step(-1) } label: {
                Image(systemName: "chevron.left").frame(width: 44, height: 44)
            }
            .opacity(activity?.meta.prevQuery == nil ? 0.25 : 1)
            .accessibilityLabel("Previous")
            Spacer()
            Text(activity?.meta.label ?? " ")
                .font(Typeface.display(22))
                .foregroundStyle(Palette.ink)
                .contentTransition(.opacity)
            Spacer()
            Button { step(1) } label: {
                Image(systemName: "chevron.right").frame(width: 44, height: 44)
            }
            .opacity(activity?.meta.nextQuery == nil ? 0.25 : 1)
            .accessibilityLabel("Next")
        }
        .font(.system(size: 17, weight: .semibold))
        .foregroundStyle(Palette.ink2)
    }

    private func step(_ dir: Int) {
        guard let meta = activity?.meta, let next = dir < 0 ? meta.prevQuery : meta.nextQuery else {
            Haptics.warning() // the edge of time: today, or the earliest year
            return
        }
        Haptics.selection()
        selectedBar = nil
        query = PeriodQuery(raw: next)
    }

    // MARK: hero

    private func hero(_ a: Activity) -> some View {
        VStack(spacing: 14) {
            Overline(text: a.meta.label)
            ring(a)
            comparison(a)
            bars(a)
        }
        .padding(20)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(Palette.surface)
                .shadow(color: Palette.ink.opacity(0.06), radius: 14, y: 6)
        )
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Palette.hairline))
        .offset(x: dragX)
        // Swipe the card to step through time; it follows the finger, then snaps.
        // Simultaneous, so a vertical drag that starts on the card still scrolls.
        .simultaneousGesture(
            DragGesture(minimumDistance: 24)
                .onChanged { v in
                    if abs(v.translation.width) > abs(v.translation.height) { dragX = v.translation.width / 3 }
                }
                .onEnded { v in
                    withAnimation(.snappy(duration: 0.24)) { dragX = 0 }
                    guard abs(v.translation.width) > 70, abs(v.translation.width) > abs(v.translation.height) else { return }
                    step(v.translation.width > 0 ? -1 : 1)
                }
        )
        .contextMenu {
            Button {
                UIPasteboard.general.string = Format.money(a.totalMinor, a.currency)
                Haptics.tap()
            } label: { Label("Copy total", systemImage: "doc.on.doc") }
            Button { path.append(filter(a, title: "Everything", items: [])) } label: {
                Label("Show every purchase", systemImage: "list.bullet")
            }
        }
    }

    /// Spending as a ring against the budget (or income, when there's no budget).
    private func ring(_ a: Activity) -> some View {
        let ceiling = a.budget?.budgetMinor ?? (a.incomeMinor > 0 ? a.incomeMinor : a.totalMinor)
        let remaining = max(0, ceiling - a.totalMinor)
        let over = a.totalMinor > ceiling && ceiling > 0
        return ZStack {
            Chart {
                ForEach(a.categories) { c in
                    SectorMark(angle: .value("Spent", max(c.totalMinor, 0)), innerRadius: .ratio(0.86), angularInset: 1)
                        .foregroundStyle(Palette.tint(c.color))
                }
                if remaining > 0 {
                    SectorMark(angle: .value("Left", remaining), innerRadius: .ratio(0.86))
                        .foregroundStyle(Palette.surfaceHi)
                }
            }
            .chartLegend(.hidden)
            .frame(width: 220, height: 220)
            .animation(.easeOut(duration: 0.3), value: a.meta)

            VStack(spacing: 4) {
                Text(Format.money(a.totalMinor, a.currency))
                    .font(Typeface.display(34))
                    .monospacedDigit()
                    .foregroundStyle(over ? Palette.deny : Palette.ink)
                    .contentTransition(.numericText(value: Double(a.totalMinor)))
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                if ceiling > 0 && ceiling != a.totalMinor {
                    Text("of \(Format.money(ceiling, a.currency))\(a.budget == nil ? " in" : "")")
                        .font(Typeface.body(14))
                        .foregroundStyle(Palette.ink3)
                        .monospacedDigit()
                }
            }
            .frame(width: 170)
        }
        .accessibilityElement(children: .combine)
    }

    private func comparison(_ a: Activity) -> some View {
        let text: String = {
            if let b = a.budget, b.budgetMinor > 0 {
                let pct = Int((Double(a.totalMinor) / Double(b.budgetMinor) * 100).rounded())
                return "\(pct)% of budget used"
            }
            guard a.prevTotalMinor > 0 else { return "Nothing to compare with yet" }
            let delta = Double(a.totalMinor - a.prevTotalMinor) / Double(a.prevTotalMinor) * 100
            let arrow = delta >= 0 ? "↑" : "↓"
            return "\(arrow) \(Int(abs(delta).rounded()))% vs \(a.meta.prevLabel ?? "before")"
        }()
        return Text(text)
            .font(Typeface.body(16))
            .foregroundStyle(Palette.ink2)
    }

    /// The trend, stacked by category. Drag across to read a day; tap through to its purchases.
    @ViewBuilder
    private func bars(_ a: Activity) -> some View {
        if a.bars.count > 1 {
            let selected = a.bars.first { $0.key == selectedBar }
            VStack(spacing: 6) {
                Text(selected.map { "\($0.label) · \(Format.money($0.totalMinor, a.currency))" } ?? " ")
                    .font(Typeface.body(14, .medium))
                    .foregroundStyle(Palette.ink2)
                    .monospacedDigit()
                Chart {
                    ForEach(a.bars) { bar in
                        ForEach(Array(bar.segments.enumerated()), id: \.offset) { _, seg in
                            BarMark(x: .value("When", bar.key), y: .value("Spent", seg.totalMinor))
                                .foregroundStyle(Palette.tint(seg.color))
                                .opacity(selectedBar == nil || selectedBar == bar.key ? 1 : 0.35)
                        }
                    }
                }
                // Every day of the window gets a slot, spent on or not, so one
                // purchase doesn't stretch across the whole chart.
                .chartXScale(domain: a.bars.map(\.key))
                .chartXSelection(value: $selectedBar)
                .chartYAxis(.hidden)
                .chartXAxis {
                    AxisMarks(values: a.bars.map(\.key)) { v in
                        if let key = v.as(String.self), let i = a.bars.firstIndex(where: { $0.key == key }),
                           i % labelStride(a) == 0 || a.bars[i].today {
                            AxisValueLabel {
                                Text(a.bars[i].label)
                                    .font(Typeface.body(11, a.bars[i].today ? .bold : .regular))
                                    .foregroundStyle(a.bars[i].today ? Palette.ink : Palette.ink4)
                            }
                        }
                    }
                }
                .frame(height: 110)
                .accessibilityLabel("Spending by \(a.meta.period == "year" ? "month" : "day")")

                if let selected, a.meta.period != "year" {
                    Button {
                        path.append(LedgerFilter(
                            title: selected.label, subtitle: a.meta.label,
                            items: [.init(name: "from", value: selected.key), .init(name: "to", value: selected.key),
                                    .init(name: "basis", value: "spend")]))
                    } label: {
                        Label("Show that day", systemImage: "arrow.right")
                            .font(Typeface.body(14, .medium))
                    }
                    .tint(accent)
                }
            }
        }
    }

    /// Every day for a week, every month for a year, every 7th day for a month.
    private func labelStride(_ a: Activity) -> Int { a.bars.count > 14 ? 7 : 1 }

    // MARK: sections

    private func netPosition(_ a: Activity) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Overline(text: "Net position")
            HStack(alignment: .firstTextBaseline) {
                figure("In", a.incomeMinor, a.currency, Palette.approve)
                Spacer()
                figure("Out", -a.totalMinor, a.currency, Palette.ink)
                Spacer()
                figure("Net", a.incomeMinor - a.totalMinor, a.currency,
                       a.incomeMinor - a.totalMinor < 0 ? Palette.deny : Palette.approve)
            }
        }
    }

    private func figure(_ label: String, _ minor: Int, _ currency: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(Typeface.body(13)).foregroundStyle(Palette.ink3)
            Text((minor > 0 && label != "Out" ? "+" : "") + Format.money(minor, currency))
                .font(Typeface.display(20))
                .monospacedDigit()
                .foregroundStyle(color)
                .contentTransition(.numericText(value: Double(minor)))
        }
    }

    private func categories(_ a: Activity) -> some View {
        let top = a.categories.map(\.totalMinor).max() ?? 1
        return VStack(alignment: .leading, spacing: 0) {
            Overline(text: "By category").padding(.bottom, 6)
            ForEach(a.categories) { c in
                Button {
                    path.append(filter(a, title: c.name, items: [.init(name: "category", value: c.categoryId ?? "none")]))
                } label: {
                    sliceRow(icon: c.icon, symbol: "tag", title: c.name, minor: c.totalMinor, share: Double(c.totalMinor) / Double(max(top, 1)),
                             color: Palette.tint(c.color), currency: a.currency)
                }
                .buttonStyle(RowPressStyle())
                .contextMenu {
                    Button { path.append(filter(a, title: c.name, items: [.init(name: "category", value: c.categoryId ?? "none")])) } label: {
                        Label("Show these purchases", systemImage: "list.bullet")
                    }
                    Button {
                        UIPasteboard.general.string = "\(c.name): \(Format.money(c.totalMinor, a.currency))"
                        Haptics.tap()
                    } label: { Label("Copy", systemImage: "doc.on.doc") }
                }
                Rule()
            }
        }
    }

    private func budgets(_ a: Activity) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Overline(text: "Budgets").padding(.bottom, 6)
            ForEach(a.budgets) { b in
                let over = b.actualMinor > b.budgetMinor
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text([b.icon, b.name].compactMap { $0 }.joined(separator: " "))
                            .font(Typeface.body(16))
                            .foregroundStyle(Palette.ink)
                        Spacer()
                        Text("\(Format.money(b.actualMinor, a.currency)) of \(Format.money(b.budgetMinor, a.currency))")
                            .font(Typeface.body(14))
                            .monospacedDigit()
                            .foregroundStyle(over ? Palette.deny : Palette.ink3)
                    }
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Palette.surfaceHi)
                            Capsule().fill(over ? Palette.deny : accent)
                                .frame(width: geo.size.width * min(1, Double(b.actualMinor) / Double(max(b.budgetMinor, 1))))
                        }
                    }
                    .frame(height: 6)
                }
                .padding(.vertical, 12)
                Rule()
            }
        }
    }

    private func members(_ a: Activity) -> some View {
        let top = a.members.map(\.totalMinor).max() ?? 1
        return VStack(alignment: .leading, spacing: 0) {
            Overline(text: "By person").padding(.bottom, 6)
            ForEach(a.members) { m in
                Button {
                    path.append(filter(a, title: m.name, items: [.init(name: "member", value: m.memberId)]))
                } label: {
                    sliceRow(icon: nil, symbol: "person", title: m.memberId == me.member.id ? "\(m.name) (you)" : m.name,
                             minor: m.totalMinor, share: Double(m.totalMinor) / Double(max(top, 1)), color: accent, currency: a.currency)
                }
                .buttonStyle(RowPressStyle())
                Rule()
            }
        }
    }

    private func places(_ a: Activity) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Overline(text: "By place")
                Spacer()
                Button {
                    Haptics.tap()
                    path.append(MapRoute(query: query))
                } label: {
                    Label("Map", systemImage: "map")
                        .font(Typeface.body(15, .semibold))
                }
                .buttonStyle(.glass)
            }
            .padding(.bottom, 6)
            let top = a.places.map(\.totalMinor).max() ?? 1
            ForEach(a.places) { p in
                Button {
                    path.append(filter(a, title: p.label, items: [.init(name: "bbox", value: p.bbox)]))
                } label: {
                    sliceRow(icon: nil, symbol: "mappin", title: p.label, minor: p.totalMinor,
                             share: Double(p.totalMinor) / Double(max(top, 1)), color: accent, currency: a.currency,
                             detail: "\(p.count) \(p.count == 1 ? "purchase" : "purchases")")
                }
                .buttonStyle(RowPressStyle())
                Rule()
            }
        }
    }

    private func sliceRow(icon: String?, symbol: String, title: String, minor: Int, share: Double,
                          color: Color, currency: String, detail: String? = nil) -> some View {
        HStack(spacing: 14) {
            CategoryTile(emoji: icon, symbol: symbol, size: 40)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(title).font(Typeface.body(16)).foregroundStyle(Palette.ink).lineLimit(1)
                    Spacer()
                    Text(Format.money(minor, currency))
                        .font(Typeface.body(16, .medium))
                        .monospacedDigit()
                        .foregroundStyle(Palette.ink)
                }
                GeometryReader { geo in
                    Capsule().fill(color).frame(width: max(4, geo.size.width * share))
                }
                .frame(height: 4)
                if let detail {
                    Text(detail).font(Typeface.body(13)).foregroundStyle(Palette.ink4)
                }
            }
        }
        .padding(.vertical, 12)
        .contentShape(Rectangle())
    }

    /// A drill-through into this window's spending, on the analytics basis.
    private func filter(_ a: Activity, title: String, items: [URLQueryItem]) -> LedgerFilter {
        LedgerFilter(title: title, subtitle: a.meta.label,
                     items: items + [.init(name: "from", value: a.meta.rangeFrom), .init(name: "to", value: a.meta.rangeTo),
                                     .init(name: "basis", value: "spend")])
    }

    private func load() async {
        guard let api = session.api else { return }
        do {
            let next: Activity = try await api.get("activity", query: query.items)
            withAnimation(.easeOut(duration: 0.24)) { activity = next }
            errorText = nil
        } catch is CancellationError {
        } catch {
            session.handle(error)
            errorText = error.localizedDescription
        }
    }
}

struct StatementRoute: Hashable {
    let month: String?
}

struct MapRoute: Hashable {
    let query: PeriodQuery
}

/// A row that dims while pressed, like a native list cell.
struct RowPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? Palette.surface2 : .clear)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
