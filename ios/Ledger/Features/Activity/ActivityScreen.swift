import SwiftUI

/// How we're doing, what changed, and who owes what, for one window. It opens
/// on the figure and its line, compared like for like with the window before;
/// then where it went, the shops, the sum of in and out, and the people.
struct ActivityScreen: View {
    let me: Me

    @Environment(Session.self) private var session
    @Environment(\.ledgerAccent) private var accent
    @State private var kind = "month"
    @State private var query = PeriodQuery.current("month")
    @State private var activity: Activity?
    @State private var errorText: String?
    @State private var path = NavigationPath()
    /// The slot under the finger on the line, and the last one it rested on.
    @State private var slot: Int?
    @State private var picked: Int?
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
                    header.padding(.top, 4)

                    if let a = activity {
                        hero(a).padding(.top, 22)
                        // A day with nothing on it has nowhere for it to have gone.
                        if a.meta.period != "day" || a.totalMinor != 0 {
                            SpendingList(activity: a, before: before(a), onOpen: { name, id in
                                path.append(filter(a, title: name, items: [.init(name: "category", value: id ?? "none")]))
                            }, onBudget: { preset in
                                if let preset { changing = preset } else { newBudget = true }
                            }, onRemove: { removing = $0 })
                            .padding(.top, 40)
                        }
                        PeopleSection(activity: a, basis: $shareBasis) { m in
                            path.append(filter(a, title: m.name, items: [.init(name: "member", value: m.memberId)]))
                        }
                        .padding(.top, 40)
                        if !a.shops.isEmpty || !a.places.isEmpty {
                            ShopList(activity: a, onShop: { s in
                                path.append(filter(a, title: s.name, items: [.init(name: "merchant", value: s.merchantId)]))
                            }, onPlace: { p in
                                path.append(filter(a, title: p.label, items: [.init(name: "bbox", value: p.bbox)]))
                            })
                            .padding(.top, 40)
                        }
                        // A single day is only "short" because it wasn't payday.
                        if a.meta.period != "day" || a.incomeMinor != 0 {
                            NetStatement(activity: a).padding(.top, 40)
                        }
                        if let l = a.lifetime { LifetimeTable(lifetime: l, currency: a.currency).padding(.top, 40) }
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
            .pullToRefresh { _ in await load() }
            .task(id: query) { await load() }
            .onChange(of: Connectivity.shared.reconnects) { Task { await load() } }
            .onChange(of: query) { slot = nil; picked = nil }
            .onChange(of: slot) { _, s in if let s { picked = s } }
            .sensoryFeedback(.selection, trigger: slot) { _, new in new != nil }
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

    private var header: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 0) {
                periodTitle.fixedSize()
                Spacer(minLength: 8)
                periodMenu
                arrows
            }
            VStack(alignment: .leading, spacing: 4) {
                // A long day's name wraps rather than widening the page.
                periodTitle.fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 0) { periodMenu; Spacer(); arrows }
            }
        }
    }

    private var periodTitle: some View {
        Text(activity?.meta.label ?? " ")
            .font(Typeface.display(22, relativeTo: .title2))
            .foregroundStyle(Palette.ink)
            .contentTransition(.opacity)
            .accessibilityAddTraits(.isHeader)
    }

    private var periodMenu: some View {
        Menu {
            Picker("Period", selection: Binding(get: { kind }, set: { show(.current($0), as: $0) })) {
                ForEach(Self.kinds, id: \.0) { Text($0.1).tag($0.0) }
            }
            if activity?.meta.nextQuery != nil {
                Button { show(.current(kind), as: kind) } label: {
                    Label(kind == "day" ? "Go to Today" : "Go to This \(kindName)", systemImage: "arrow.uturn.forward")
                }
            }
        } label: { GlassMenuLabel(kindName) }
        .buttonStyle(.glass)
        .accessibilityLabel("Period, \(kindName)")
    }

    private var kindName: String { Self.kinds.first { $0.0 == kind }?.1 ?? "" }

    private var arrows: some View {
        HStack(spacing: 0) {
            Button { step(-1) } label: { Image(systemName: "chevron.left").frame(width: 44, height: 44) }
                .opacity(activity?.meta.prevQuery == nil ? 0.25 : 1)
                .accessibilityLabel("Previous")
            Button { step(1) } label: { Image(systemName: "chevron.right").frame(width: 44, height: 44) }
                .opacity(activity?.meta.nextQuery == nil ? 0.25 : 1)
                .accessibilityLabel("Next")
        }
        .font(.system(size: 17, weight: .semibold))
        .foregroundStyle(Palette.ink)
        .padding(.trailing, -12)
    }

    private func show(_ next: PeriodQuery, as kind: String) {
        Haptics.selection()
        self.kind = kind
        query = next
    }

    private func step(_ dir: Int) {
        guard let meta = activity?.meta, let next = dir < 0 ? meta.prevQuery : meta.nextQuery else {
            Haptics.warning() // the edge of time: today, or the earliest year
            return
        }
        show(PeriodQuery(raw: next), as: kind)
    }

    /// What this window is compared with, by name: "last month" would be wrong
    /// for anyone who has stepped back to June.
    private func before(_ a: Activity) -> String {
        let first = a.comparison?.points.first?.key
        switch a.meta.period {
        case "month": return first.flatMap(SpendingTrack.monthName) ?? "the month before"
        case "year": return first.map { String($0.prefix(4)) } ?? "the year before"
        case "week": return a.meta.nextQuery == nil ? "last week" : "the week before"
        default: return a.meta.nextQuery == nil ? "yesterday" : "the day before"
        }
    }

    // MARK: hero

    private func hero(_ a: Activity) -> some View {
        let track = SpendingTrack(a)
        return VStack(spacing: 0) {
            VStack(spacing: 6) {
                SplitFigure(minor: slot.flatMap { track?.total(at: $0) } ?? a.totalMinor, currency: a.currency)
                Text(slot.flatMap { n in track.map { "Spent by \($0.name(of: n))" } } ?? "Spent")
                    .font(Typeface.body(17, .medium))
                    .foregroundStyle(Palette.ink2)
                comparison(a, track)
                    .font(Typeface.body(15))
                    .foregroundStyle(Palette.ink3)
                    .multilineTextAlignment(.center)
            }
            .monospacedDigit()
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .offset(x: dragX)
            // Swipe the figure to step through time; it follows the finger, then snaps.
            // Simultaneous, so a vertical drag that starts on it still scrolls.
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
                } label: { Label("Copy Total", systemImage: "doc.on.doc") }
                Button { path.append(filter(a, title: "Everything", items: [])) } label: {
                    Label("Show Every Purchase", systemImage: "list.bullet")
                }
            }

            if let track, track.hasPrevious || a.totalMinor != 0 {
                SpendingLine(track: track, slot: $slot).padding(.top, 20)
                underLine(a, track).padding(.top, 10)
            } else {
                // A clean leaf: nothing has been written on it.
                LedgerPaper()
                    .frame(height: 120)
                    .overlay {
                        Text(a.meta.nextQuery == nil ? "Nothing spent yet." : "Nothing spent.")
                            .font(Typeface.display(20, relativeTo: .title3))
                            .foregroundStyle(Palette.ink2)
                            .padding(.horizontal, 20)
                    }
                    .padding(.top, 20)
            }
            if let budget = a.budget, budget.budgetMinor > 0 { budgetLine(a, budget).padding(.top, 20) }
            if a.meta.period == "month" { statementLink(a).padding(.top, 14) }
        }
    }

    /// Like for like: the same number of days of the window before.
    private func comparison(_ a: Activity, _ track: SpendingTrack?) -> Text? {
        let now: Int, then: Int, partial: Bool
        if let n = slot, let track {
            guard track.hasPrevious else { return nil }
            // On today itself the server's figure is the exact one: a year's slots are whole months.
            (now, then) = (track.total(at: n), n == track.reached ? a.comparison?.prevMinor ?? 0 : track.previousTotal(at: n))
            partial = true
        } else if a.comparison != nil {
            guard let c = a.fairComparison else { return nil }
            (now, then, partial) = (a.totalMinor, c.prevMinor, !c.complete)
        } else {
            // A day, or a server that can't say: only whole windows compare fairly.
            guard a.meta.period == "day" || a.meta.nextQuery != nil, a.prevTotalMinor != 0 else { return nil }
            (now, then, partial) = (a.totalMinor, a.prevTotalMinor, false)
        }
        let tail = partial ? " by the same point" : ""
        let diff = now - then
        if abs(diff) < 100 { return Text("About the same as \(before(a))\(tail)") }
        let amount = Text(Format.money(abs(diff), a.currency)).fontWeight(.semibold)
            .foregroundStyle(diff < 0 ? Palette.approve : Palette.ink)
        return Text("\(amount) \(diff < 0 ? "less" : "more") than \(before(a))\(tail)")
    }

    /// Which line is which, and the way into the day last touched.
    private func underLine(_ a: Activity, _ track: SpendingTrack) -> some View {
        HStack(spacing: 14) {
            key(a.meta.period == "month" ? SpendingTrack.monthName(a.meta.rangeFrom) ?? a.meta.label : "This \(a.meta.period)",
                Palette.ink, 2.5)
            if track.hasPrevious { key(before(a).prefix(1).uppercased() + before(a).dropFirst(), Palette.ink4.opacity(0.55), 1.5) }
            Spacer(minLength: 0)
            if let picked, track.bars[picked - 1].totalMinor == 0 {
                Text("Nothing on \(track.name(of: picked))")
                    .font(Typeface.body(14, relativeTo: .subheadline))
                    .foregroundStyle(Palette.ink3)
            } else if let picked {
                Button {
                    let bar = track.bars[picked - 1]
                    if a.meta.period == "year" {
                        show(PeriodQuery(raw: "period=month&month=\(bar.key)"), as: "month")
                    } else {
                        path.append(LedgerFilter(title: track.name(of: picked), subtitle: a.meta.label,
                                                 items: [.init(name: "from", value: bar.key), .init(name: "to", value: bar.key),
                                                         .init(name: "basis", value: "spend")]))
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text("Open \(track.name(of: picked))")
                        Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold))
                    }
                    .font(Typeface.body(14, .semibold, relativeTo: .subheadline))
                    .foregroundStyle(accent)
                    .padding(.vertical, 12)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.vertical, -12)
                .transition(.opacity)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }

    private func key(_ text: String, _ color: Color, _ width: CGFloat) -> some View {
        HStack(spacing: 6) {
            Capsule().fill(color).frame(width: 16, height: width)
            Text(text).font(Typeface.body(13, .medium, relativeTo: .footnote)).foregroundStyle(Palette.ink3)
        }
    }

    /// What's left, and what that comes to a day while there are days to go.
    private func budgetLine(_ a: Activity, _ b: Activity.Budget) -> some View {
        let left = b.budgetMinor - b.actualMinor
        let days = a.bars.firstIndex(where: \.today).map { a.bars.count - $0 } ?? 0
        return VStack(spacing: 3) {
            CoinGauge(share: Double(b.actualMinor) / Double(b.budgetMinor), color: accent,
                      today: days > 0 ? Double(a.bars.count - days + 1) / Double(a.bars.count) : nil)
                .frame(maxWidth: 280)
                .padding(.bottom, 6)
            if left < 0 {
                Text("\(Format.money(-left, a.currency)) over budget")
                    .font(Typeface.body(17, .semibold))
                    .foregroundStyle(Palette.deny)
            } else {
                Text("\(Format.money(left, a.currency)) left of \(Format.money(b.budgetMinor, a.currency))")
                    .font(Typeface.body(17, .semibold))
                    .foregroundStyle(Palette.ink)
                if days > 1 {
                    Text("\(Format.whole(left / days, a.currency, grouped: true)) a day for the next \(days) days")
                        .font(Typeface.body(15))
                        .foregroundStyle(Palette.ink3)
                }
            }
        }
        .monospacedDigit()
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private func statementLink(_ a: Activity) -> some View {
        Button {
            path.append(StatementRoute(month: String(a.meta.rangeFrom.prefix(7))))
        } label: {
            HStack(spacing: 6) {
                HarmonyFace(size: 24)
                Text("Read the \(SpendingTrack.monthName(a.meta.rangeFrom) ?? a.meta.label) statement")
            }
            .font(Typeface.body(15, .semibold))
            .foregroundStyle(Palette.ink)
            .padding(.horizontal, 4)
            .frame(minHeight: 28)
        }
        .buttonStyle(.glass)
        .accessibilityLabel("Monthly statement")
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
