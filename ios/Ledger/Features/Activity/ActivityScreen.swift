import Charts
import SwiftUI

/// Where the money went, for one window. The web's Activity page, section for
/// section, with the iPhone's affordances: a native period control, swipe the
/// hero to step through time, scrub the bars, hold any row for more.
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
    @State private var shareBasis = "equal"
    @State private var newBudget = false
    @State private var changing: BudgetSheet.Preset?
    @State private var removing: Activity.Scheduled?

    private static let kinds = [("day", "Day"), ("week", "Week"), ("month", "Month"), ("year", "Year")]

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Picker("Period", selection: $kind) {
                        ForEach(Self.kinds, id: \.0) { Text($0.1).tag($0.0) }
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 300)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 4)

                    stepper.padding(.top, 10)

                    if let a = activity {
                        hero(a).padding(.top, 10)
                        netPosition(a).padding(.top, 28)
                        if a.showBudgets && (a.budget != nil || !a.budgets.isEmpty || a.isOwner) {
                            budgets(a).padding(.top, 28)
                        }
                        categories(a).padding(.top, 28)
                        if !a.places.isEmpty { places(a).padding(.top, 28) }
                        members(a).padding(.top, 28)
                        if let s = a.settlement, a.totalMinor > 0 { settleUp(a, s).padding(.top, 28) }
                        if let l = a.lifetime { lifetime(a, l).padding(.top, 28) }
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
            .sensoryFeedback(.selection, trigger: shareBasis)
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
                // The web shows the map only once this workspace has pinned anything.
                if activity?.hasPlaces == true {
                    ToolbarSpacer(.fixed, placement: .topBarTrailing)
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            Haptics.tap()
                            path.append(MapRoute(query: query))
                        } label: { Image(systemName: "map") }
                        .accessibilityLabel("Spending map")
                    }
                }
            }
            #if DEBUG
            .onAppear {
                if UserDefaults.standard.string(forKey: "LedgerActivity") == "statement", path.isEmpty {
                    path.append(StatementRoute(month: nil))
                }
                if UserDefaults.standard.string(forKey: "LedgerSheet") == "newBudget" { newBudget = true }
            }
            #endif
            .navigationDestination(for: StatementRoute.self) { route in
                StatementScreen(me: me, month: route.month, onShow: { path.append($0) }, onOpen: { path.append($0) })
            }
            .navigationDestination(for: MapRoute.self) { route in
                SpendingMapScreen(me: me, query: route.query) { path.append($0) }
            }
            .sheet(isPresented: $newBudget) {
                if let a = activity {
                    BudgetSheet(activity: a) { Task { await load() } }
                }
            }
            .sheet(item: $changing) { preset in
                if let a = activity {
                    BudgetSheet(activity: a, preset: preset) { Task { await load() } }
                }
            }
            .confirmationDialog("Remove the budget starting \(removing?.label ?? "")?",
                                isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                                titleVisibility: .visible) {
                Button("Remove", role: .destructive) {
                    if let r = removing { Task { await removeScheduled(r) } }
                }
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
                .font(Typeface.display(20))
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

    private func overallPct(_ a: Activity) -> Double? {
        guard let b = a.budget, b.budgetMinor > 0 else { return nil }
        return Double(b.actualMinor) / Double(b.budgetMinor)
    }

    private func overBudget(_ a: Activity) -> Bool { (overallPct(a) ?? 0) > 1 }

    private func hero(_ a: Activity) -> some View {
        VStack(spacing: 0) {
            Overline(text: a.meta.label)
            ring(a).padding(.top, 16)
            comparison(a).padding(.top, 18)
            if a.meta.period == "month" {
                Button {
                    path.append(StatementRoute(month: String(a.meta.rangeFrom.prefix(7))))
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "sparkles").foregroundStyle(accent)
                        Text("Read the \(a.meta.label) statement")
                    }
                    .font(Typeface.body(13, .medium))
                    .foregroundStyle(Palette.ink2)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .overlay(Capsule().strokeBorder(Palette.hairline))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .padding(.top, 14)
                .accessibilityLabel("Monthly statement")
            }
            bars(a).padding(.top, 18)
        }
        .padding(22)
        .frame(maxWidth: .infinity)
        .background {
            let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
            shape.fill(Palette.surface)
                .overlay(
                    RadialGradient(colors: [accent.opacity(0.22), .clear], center: UnitPoint(x: 0.85, y: -0.1),
                                   startRadius: 0, endRadius: 300)
                        .clipShape(shape))
                .shadow(color: Palette.ink.opacity(0.06), radius: 14, y: 6)
        }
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

    /// Spending by category as a ring, against the overall budget when there is
    /// one (the web's CategoryRing): the unspent part of the budget is the track.
    private func ring(_ a: Activity) -> some View {
        let cap = a.budget?.budgetMinor ?? 0
        let remaining = max(0, cap - a.totalMinor)
        let over = overBudget(a)
        let slices = a.categories.sorted { $0.totalMinor > $1.totalMinor }
        return ZStack {
            Chart {
                ForEach(slices) { c in
                    SectorMark(angle: .value("Spent", max(c.totalMinor, 0)), innerRadius: .ratio(0.86), angularInset: 1)
                        .foregroundStyle(Palette.tint(c.color))
                }
                if remaining > 0 || a.totalMinor == 0 {
                    SectorMark(angle: .value("Left", max(remaining, 1)), innerRadius: .ratio(0.86))
                        .foregroundStyle(Palette.surfaceHi)
                }
            }
            .chartLegend(.hidden)
            .frame(width: 210, height: 210)
            .animation(.easeOut(duration: 0.3), value: a.meta)

            VStack(spacing: 4) {
                Text(Format.money(a.totalMinor, a.currency))
                    .font(Typeface.display(30))
                    .monospacedDigit()
                    .foregroundStyle(over ? Palette.deny : Palette.ink)
                    .contentTransition(.numericText(value: Double(a.totalMinor)))
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                if let b = a.budget, b.budgetMinor > 0 {
                    Text("of \(Format.money(b.budgetMinor, a.currency))")
                        .font(Typeface.body(13))
                        .foregroundStyle(Palette.ink3)
                        .monospacedDigit()
                }
            }
            .frame(width: 160)
        }
        .accessibilityElement(children: .combine)
    }

    /// The line under the ring: how much of the budget is gone, or, with no
    /// budget, how this window compares with the one before — worded as the web.
    @ViewBuilder
    private func comparison(_ a: Activity) -> some View {
        let line: (String, Color)? = {
            if let pct = overallPct(a) {
                return pct > 1
                    ? ("\(Format.pct((pct - 1) * 100)) over budget", Palette.deny)
                    : ("\(Format.pct(pct * 100)) of budget used", Palette.ink3)
            }
            let prevLabel = a.meta.prevLabel ?? "before"
            if a.prevTotalMinor == 0 {
                return a.totalMinor > 0 ? ("First \(a.meta.period) of tracking", Palette.ink3) : nil
            }
            let pct = Double(a.totalMinor) / Double(a.prevTotalMinor) * 100
            if Int(pct.rounded()) == 100 { return ("Same as \(prevLabel)", Palette.ink3) }
            let up = pct > 100
            return ("\(Format.pct(abs(pct - 100))) \(up ? "more" : "less") than \(prevLabel)", up ? Palette.deny : Palette.approve)
        }()
        if let line {
            Text(line.0)
                .font(Typeface.body(14, .medium))
                .foregroundStyle(line.1)
        }
    }

    /// The trend, stacked by category. Drag across to read a day; tap through to its purchases.
    @ViewBuilder
    private func bars(_ a: Activity) -> some View {
        if a.bars.count > 1 {
            let selected = a.bars.first { $0.key == selectedBar }
            VStack(spacing: 6) {
                Text(selected.map { "\($0.label) · \(Format.money($0.totalMinor, a.currency))" } ?? " ")
                    .font(Typeface.body(13, .medium))
                    .foregroundStyle(Palette.ink2)
                    .monospacedDigit()
                Chart {
                    ForEach(a.bars) { bar in
                        if bar.segments.isEmpty {
                            BarMark(x: .value("When", bar.key), y: .value("Spent", bar.totalMinor))
                                .foregroundStyle(bar.today ? accent : Palette.surfaceHi)
                        }
                        ForEach(Array(bar.segments.enumerated()), id: \.offset) { _, seg in
                            BarMark(x: .value("When", bar.key), y: .value("Spent", seg.totalMinor))
                                .foregroundStyle(Palette.tint(seg.color))
                                .opacity(selectedBar == nil ? (bar.today ? 1 : 0.75) : selectedBar == bar.key ? 1 : 0.3)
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
                           let text = axisLabel(a, i) {
                            AxisValueLabel {
                                Text(text)
                                    .font(Typeface.body(11, .medium))
                                    .foregroundStyle(a.bars[i].today && a.meta.period != "month" ? Palette.ink : Palette.ink3)
                            }
                        }
                    }
                }
                .frame(height: 80)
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

    /// A month is labelled by week (W1…W5) as on the web; a week by day, a year by month.
    private func axisLabel(_ a: Activity, _ i: Int) -> String? {
        let bar = a.bars[i]
        if a.meta.period == "month" {
            if let w = bar.weekLabel { return w }
            return a.bars.contains(where: { $0.weekLabel != nil }) ? nil : (i % 7 == 0 ? bar.label : nil)
        }
        return bar.label
    }

    // MARK: net position

    private func netPosition(_ a: Activity) -> some View {
        let net = a.incomeMinor - a.totalMinor - a.savingsMinor + a.releasedMinor
        let over = overBudget(a)
        let bad = net < 0 || over
        let prevNet = a.prevIncomeMinor != 0
            ? a.prevIncomeMinor - a.prevTotalMinor - a.savingsMinor + a.releasedMinor : 0
        let sp = a.incomeMinor > 0 ? Double(net) / Double(a.incomeMinor) * 100 : 0
        let summary: String = {
            if a.incomeMinor == 0 { return "No income recorded this \(a.meta.period)" }
            if a.onHandMinor > 0 {
                let held = "\(Format.money(a.onHandMinor, a.currency)) in buckets"
                return sp >= 0 && !over ? "\(held) · \(Format.pct(sp)) free" : held
            }
            if sp >= 0 { return "Saving \(Format.pct(sp)) of what came in" }
            return "Spending more than income this \(a.meta.period)"
        }()

        return VStack(alignment: .leading, spacing: 12) {
            Overline(text: "Net position").padding(.horizontal, 4)
            HStack(alignment: .top, spacing: 10) {
                // Every row is its signed contribution to the Net figure beside it.
                VStack(spacing: 0) {
                    netRow("In", Palette.approve, a.incomeMinor, a.currency)
                    netRow("Out", Palette.ink3, -a.totalMinor, a.currency)
                    Rule()
                    netRow("From buckets", Palette.ink3, a.releasedMinor, a.currency)
                    netRow("Saved", Palette.seal, -a.savingsMinor, a.currency)
                }
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(card(Palette.surface))

                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    Text(over ? "OVER BUDGET" : "NET")
                        .font(Typeface.body(11, .semibold))
                        .tracking(0.9)
                        .foregroundStyle(bad ? Palette.deny : Palette.approve)
                    Text(Format.signed(net, a.currency))
                        .font(Typeface.body(19, .semibold))
                        .monospacedDigit()
                        .foregroundStyle(net < 0 ? Palette.deny : Palette.approve)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .padding(.top, 2)
                        .contentTransition(.numericText(value: Double(net)))
                    if prevNet != 0 && net != prevNet {
                        let change: Double? = a.incomeMinor > 0 ? Double(net - prevNet) / Double(a.incomeMinor) * 100 : nil
                        let up = net > prevNet
                        HStack(spacing: 3) {
                            Image(systemName: up ? "chart.line.uptrend.xyaxis" : "chart.line.downtrend.xyaxis")
                                .font(.system(size: 10, weight: .bold))
                            Text(change.map { "\(Format.pct(abs($0))) vs \(a.meta.prevLabel ?? "before")" }
                                 ?? "\(up ? "up" : "down") vs \(a.meta.prevLabel ?? "before")")
                        }
                        .font(Typeface.body(11, .semibold))
                        .foregroundStyle(up ? Palette.approve : Palette.deny)
                        .padding(.top, 4)
                    }
                    Rule().padding(.top, 12)
                    Text(summary)
                        .font(Typeface.body(12))
                        .foregroundStyle(Palette.ink3)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 10)
                        .padding(.horizontal, 12)
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(card(Palette.surface.mix(with: bad ? Palette.deny : Palette.approve, by: 0.08)))
            }
            .fixedSize(horizontal: false, vertical: true)

            if a.overdraftMinor > 0 {
                Text("\(Format.money(a.overdraftMinor, a.currency)) charged to buckets past their balance")
                    .font(Typeface.body(13))
                    .foregroundStyle(Palette.pending)
                    .padding(.horizontal, 4)
            }
        }
    }

    private func netRow(_ label: String, _ color: Color, _ minor: Int, _ currency: String) -> some View {
        HStack {
            Text(label).font(Typeface.body(13, .medium)).foregroundStyle(color)
            Spacer(minLength: 6)
            Text(Format.signed(minor, currency))
                .font(Typeface.body(15, .semibold))
                .monospacedDigit()
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
    }

    private func card(_ fill: Color) -> some View {
        RoundedRectangle(cornerRadius: 18, style: .continuous)
            .fill(fill)
            .shadow(color: Palette.ink.opacity(0.05), radius: 8, y: 3)
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Palette.hairline))
    }

    // MARK: budgets

    private func budgets(_ a: Activity) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Overline(text: "Budgets").padding(.horizontal, 4).padding(.bottom, 12)

            if !a.scheduledBudgets.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    Overline(text: "Scheduled").padding(.bottom, 6)
                    ForEach(a.scheduledBudgets) { s in
                        HStack(spacing: 8) {
                            (Text([s.categoryIcon, s.categoryName ?? "Everything"].compactMap { $0 }.joined(separator: " "))
                                .foregroundStyle(Palette.ink2)
                             + Text(" · \(s.period == "week" ? "weekly" : "monthly") from \(s.label)")
                                .foregroundStyle(Palette.ink3))
                                .font(Typeface.body(14))
                            Spacer()
                            Text(Format.money(s.amountMinor, a.currency))
                                .font(Typeface.body(14))
                                .monospacedDigit()
                                .foregroundStyle(Palette.ink)
                        }
                        .padding(.vertical, 6)
                        .contentShape(Rectangle())
                        // Hold to remove, the way iOS takes things off a list that isn't a List.
                        .contextMenu {
                            if a.isOwner {
                                Button(role: .destructive) { removing = s } label: {
                                    Label("Remove", systemImage: "trash")
                                }
                            }
                        }
                        .accessibilityActions {
                            if a.isOwner { Button("Remove") { removing = s } }
                        }
                    }
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Palette.surface2))
                .padding(.bottom, 16)
            }

            VStack(spacing: 0) {
                if let b = a.budget {
                    budgetRow(a, title: "Everything", categoryId: nil, b.actualMinor, b.budgetMinor)
                }
                ForEach(a.budgets) { b in
                    budgetRow(a, title: [b.icon, b.name].compactMap { $0 }.joined(separator: " "),
                              categoryId: b.categoryId, b.actualMinor, b.budgetMinor)
                }
                if a.isOwner {
                    // A list you can add to ends with the way to add to it.
                    Button { newBudget = true } label: {
                        Label("Add Budget", systemImage: "plus.circle.fill")
                            .font(Typeface.body(16, .medium))
                            .foregroundStyle(accent)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 12)
                            .padding(.horizontal, 4)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(RowPressStyle())
                }
            }
        }
    }

    /// Tap to change it (the owner) or to see what went against it.
    private func budgetRow(_ a: Activity, title: String, categoryId: String?, _ actual: Int, _ budget: Int) -> some View {
        let over = actual > budget
        let drill = filter(a, title: title, items: categoryId.map { [.init(name: "category", value: $0)] } ?? [])
        let preset = BudgetSheet.Preset(categoryId: categoryId ?? "", amountMinor: budget)
        return Button {
            if a.isOwner { changing = preset } else { path.append(drill) }
        } label: {
            VStack(alignment: .leading, spacing: 9) {
                HStack(alignment: .firstTextBaseline) {
                    Text(title).font(Typeface.body(16)).foregroundStyle(Palette.ink).lineLimit(1)
                    Spacer()
                    Text("\(Format.money(actual, a.currency)) / \(Format.money(budget, a.currency))")
                        .font(Typeface.body(15))
                        .monospacedDigit()
                        .foregroundStyle(over ? Palette.deny : Palette.ink3)
                }
                Meter(share: Double(actual) / Double(max(budget, 1)), color: over ? Palette.deny : Palette.approve)
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
        .contextMenu {
            if a.isOwner {
                Button { changing = preset } label: { Label("Change Budget", systemImage: "slider.horizontal.3") }
            }
            Button { path.append(drill) } label: { Label("Show Purchases", systemImage: "list.bullet") }
        }
        .accessibilityHint(a.isOwner ? "Change this budget" : "Show these purchases")
    }

    // MARK: breakdowns

    /// Rows with chevrons say they go somewhere; the heading needn't.
    private func sectionHead(_ title: String, hint: Bool = false) -> some View {
        Overline(text: title).padding(.horizontal, 4)
    }

    private func nothingSpent(_ a: Activity) -> some View {
        Text("Nothing spent this \(a.meta.period).")
            .font(Typeface.body(15))
            .foregroundStyle(Palette.ink3)
            .padding(.horizontal, 4)
    }

    private func categories(_ a: Activity) -> some View {
        let top = max(1, a.categories.map(\.totalMinor).max() ?? 1)
        return VStack(alignment: .leading, spacing: 0) {
            sectionHead("By category", hint: !a.categories.isEmpty).padding(.bottom, 8)
            if a.categories.isEmpty { nothingSpent(a) }
            ForEach(a.categories) { c in
                let drill = filter(a, title: c.name, items: [.init(name: "category", value: c.categoryId ?? "none")])
                Button { path.append(drill) } label: {
                    VStack(spacing: 9) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Circle().fill(Palette.tint(c.color)).frame(width: 10, height: 10)
                                .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
                            Text(c.name).font(Typeface.body(16)).foregroundStyle(Palette.ink).lineLimit(1)
                            Spacer()
                            Text(Format.money(c.totalMinor, a.currency))
                                .font(Typeface.body(16))
                                .monospacedDigit()
                                .foregroundStyle(Palette.ink2)
                            Text(Format.pct(min(100, Double(c.totalMinor) / Double(max(a.totalMinor, 1)) * 100)))
                                .font(Typeface.body(12))
                                .monospacedDigit()
                                .foregroundStyle(Palette.ink3)
                            Chevron()
                        }
                        Meter(share: Double(c.totalMinor) / Double(top), color: Palette.tint(c.color))
                    }
                    .padding(.horizontal, 4)
                    .padding(.vertical, 11)
                    .contentShape(Rectangle())
                }
                .buttonStyle(RowPressStyle())
                .accessibilityLabel("\(c.name), \(Format.money(c.totalMinor, a.currency)) · see purchases")
                .contextMenu {
                    Button { path.append(drill) } label: { Label("Show these purchases", systemImage: "list.bullet") }
                    Button {
                        UIPasteboard.general.string = "\(c.name): \(Format.money(c.totalMinor, a.currency))"
                        Haptics.tap()
                    } label: { Label("Copy", systemImage: "doc.on.doc") }
                }
            }
        }
    }

    private func places(_ a: Activity) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionHead("By place", hint: true).padding(.bottom, 8)
            Rule()
            ForEach(a.places) { p in
                Button {
                    path.append(filter(a, title: p.label, items: [.init(name: "bbox", value: p.bbox)]))
                } label: {
                    plainRow(a, symbol: "mappin.and.ellipse", title: p.label, count: p.count, minor: p.totalMinor)
                }
                .buttonStyle(RowPressStyle())
                Rule()
            }
        }
    }

    private func members(_ a: Activity) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionHead("By member", hint: !a.members.isEmpty).padding(.bottom, 8)
            if a.members.isEmpty { nothingSpent(a) } else { Rule() }
            ForEach(a.members) { m in
                Button {
                    path.append(filter(a, title: m.name, items: [.init(name: "member", value: m.memberId)]))
                } label: {
                    plainRow(a, symbol: nil, title: m.name, count: nil, minor: m.totalMinor)
                }
                .buttonStyle(RowPressStyle())
                Rule()
            }
        }
    }

    private func plainRow(_ a: Activity, symbol: String?, title: String, count: Int?, minor: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if let symbol {
                Image(systemName: symbol).font(.system(size: 14)).foregroundStyle(Palette.ink4)
            }
            Text(title).font(Typeface.body(16)).foregroundStyle(Palette.ink).lineLimit(1)
            if let count {
                Text("\(count)").font(Typeface.body(12)).monospacedDigit().foregroundStyle(Palette.ink3)
            }
            Spacer()
            Text(Format.money(minor, a.currency))
                .font(Typeface.body(16, .medium))
                .monospacedDigit()
                .foregroundStyle(Palette.ink)
            Chevron()
        }
        .padding(.vertical, 14)
        .padding(.horizontal, 2)
        .contentShape(Rectangle())
    }

    // MARK: settle up

    private func settleUp(_ a: Activity, _ both: Activity.Settlements) -> some View {
        let s = shareBasis == "income" ? both.income : both.equal
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                Overline(text: "Settle up")
                Spacer()
                Picker("Fair share basis", selection: $shareBasis) {
                    Text("Evenly").tag("equal")
                    Text("By income").tag("income")
                }
                .pickerStyle(.segmented)
                .frame(width: 180)
            }
            .padding(.horizontal, 4)
            .padding(.bottom, 10)
            Rule()
            ForEach(s.shares) { share in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    (Text(share.name).font(Typeface.body(16)).foregroundStyle(Palette.ink)
                     + Text(" · paid \(Format.money(share.paidMinor, a.currency)) · share \(Format.money(share.fairShareMinor, a.currency))")
                        .font(Typeface.body(12)).foregroundStyle(Palette.ink3))
                        .monospacedDigit()
                    Spacer(minLength: 6)
                    Group {
                        if share.owedMinor > 0 {
                            Text("owes \(Format.money(share.owedMinor, a.currency))").foregroundStyle(Palette.pending)
                        } else if share.owedMinor < 0 {
                            Text("is owed \(Format.money(-share.owedMinor, a.currency))").foregroundStyle(Palette.approve)
                        } else {
                            Text("even").foregroundStyle(Palette.ink3)
                        }
                    }
                    .font(Typeface.body(16, .medium))
                    .monospacedDigit()
                    .fixedSize()
                }
                .padding(.vertical, 12)
                .padding(.horizontal, 2)
                Rule()
            }
            if !s.transfers.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Overline(text: "To settle").padding(.bottom, 2)
                    ForEach(s.transfers) { t in
                        (Text("\(t.fromName) pays \(t.toName) ").foregroundStyle(Palette.ink2)
                         + Text(Format.money(t.amountMinor, a.currency)).fontWeight(.semibold).foregroundStyle(Palette.ink))
                            .font(Typeface.body(15))
                            .monospacedDigit()
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Palette.surface2))
                .padding(.top, 12)
            }
            Text("Fair shares of this \(a.meta.period)'s shared spending\(s.basis == "income" ? ", weighted by what each person earned" : "").\(s.transfers.isEmpty ? " Already even." : "")")
                .font(Typeface.body(12))
                .foregroundStyle(Palette.ink3)
                .padding(.top, 8)
                .padding(.horizontal, 4)
        }
    }

    // MARK: lifetime

    private func lifetime(_ a: Activity, _ l: Activity.Lifetime) -> some View {
        // Widest figures first: in and spent, kept back, never left (the web's rows).
        VStack(alignment: .leading, spacing: 8) {
            Overline(text: "Lifetime").padding(.horizontal, 4).padding(.bottom, 2)
            HStack(spacing: 8) {
                lifeTile("Earned", l.earnedMinor, Palette.ink, "Income recorded", a.currency)
                lifeTile("Approved", l.approvedMinor, Palette.approve, "Total spent", a.currency)
            }
            .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                lifeTile("Saved", l.savedMinor, Palette.seal, "Set aside", a.currency)
                lifeTile("Refunded", l.refundedMinor, Palette.info, "Came back", a.currency)
            }
            .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                lifeTile("Denied", l.deniedMinor, Palette.deny, "Turned down", a.currency)
                lifeTile("Cancelled", l.cancelledMinor, Palette.ink3, "Voided", a.currency)
                lifeTile("Let go", l.letGoMinor, Palette.seal, "Slept on, then passed", a.currency)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func lifeTile(_ label: String, _ minor: Int, _ tone: Color, _ hint: String, _ currency: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(label.uppercased())
                .font(Typeface.body(11, .semibold))
                .tracking(0.9)
                .foregroundStyle(tone)
            Text(Format.money(minor, currency))
                .font(Typeface.body(16, .semibold))
                .monospacedDigit()
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(hint)
                .font(Typeface.body(11))
                .foregroundStyle(Palette.ink3)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(card(Palette.surface))
        .accessibilityElement(children: .combine)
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

    private func removeScheduled(_ s: Activity.Scheduled) async {
        guard let api = session.api else { return }
        do {
            try await api.act("activity", "removeScheduledBudget", ["budgetId": s.id])
            Haptics.success()
            await load()
        } catch {
            session.handle(error)
            Haptics.warning()
        }
    }
}

/// A rounded bar on a faint track: budgets and categories on the web.
struct Meter: View {
    let share: Double
    let color: Color
    var height: CGFloat = 10

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.surface2)
                if share > 0 {
                    Capsule().fill(color)
                        .frame(width: max(height, geo.size.width * min(1, share)))
                }
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// The small trailing chevron on a row that goes somewhere.
struct Chevron: View {
    var body: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(Palette.ink4)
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
