import SwiftUI

/// Money already spoken for before anything discretionary: recurring charges
/// and buckets, one tab as on the web. The calendar of what's coming sits one
/// tap away in the toolbar.
struct PlanScreen: View {
    let me: Me

    enum Part: String, Hashable { case recurring, buckets }

    @Environment(Session.self) private var session
    @Environment(\.ledgerAccent) private var accent
    @State private var part = PlanScreen.initialPart
    @State private var page: PlanPage?
    @State private var errorText: String?
    @State private var path = NavigationPath()
    @State private var category: String?
    @State private var showEnded = false
    @State private var ending: RecurringRule?
    @State private var changed = 0
    @State private var sheet: PlanSheet?
    @State private var archiving: Bucket?
    @State private var showArchived = false

    private enum PlanSheet: Identifiable {
        case newRule, editRule(RecurringRule), restartRule(RecurringRule)
        case newBucket, editBucket(Bucket), moveMoney(Bucket)
        case newAllowance, changeAllowance(Bucket)
        var id: String {
            switch self {
            case .newRule: "newRule"
            case .editRule(let r): "edit\(r.id)"
            case .restartRule(let r): "restart\(r.id)"
            case .newBucket: "newBucket"
            case .editBucket(let b): "editBucket\(b.id)"
            case .moveMoney(let b): "move\(b.id)"
            case .newAllowance: "newAllowance"
            case .changeAllowance(let b): "allowance\(b.id)"
            }
        }
    }

    /// Debug builds: `-LedgerPlan buckets` or `-LedgerPlan calendar` at launch.
    private static var initialPart: Part {
        #if DEBUG
        UserDefaults.standard.string(forKey: "LedgerPlan") == "buckets" ? .buckets : .recurring
        #else
        .recurring
        #endif
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Picker("Plan", selection: $part) {
                        Text("Recurring").tag(Part.recurring)
                        Text("Buckets").tag(Part.buckets)
                    }
                    .pickerStyle(.segmented)
                    .padding(.top, 4)

                    if let page {
                        switch part {
                        case .recurring: recurring(page.recurring).padding(.top, 16)
                        case .buckets: buckets(page.buckets).padding(.top, 16)
                        }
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
            .navigationTitle("Plan")
            .navigationSubtitle(me.workspace.name)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { HarmonyButton() }
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
                ToolbarItem(placement: .topBarTrailing) {
                    Button { path.append(CalendarRoute()) } label: {
                        Image(systemName: "calendar")
                    }
                    .accessibilityLabel("Calendar")
                }
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
                ToolbarItem(placement: .topBarTrailing) {
                    Button { sheet = part == .recurring ? .newRule : .newBucket } label: {
                        Image(systemName: "plus")
                    }
                    .buttonStyle(.glassProminent)
                    .disabled(page == nil)
                    .accessibilityLabel(part == .recurring ? "New recurring charge" : "New bucket")
                }
            }
            .sheet(item: $sheet) { s in
                if let page {
                    switch s {
                    case .newRule: RecurringSheet(me: me, plan: page.recurring, mode: .create, onSaved: saved)
                    case .editRule(let r): RecurringSheet(me: me, plan: page.recurring, mode: .edit(r), onSaved: saved)
                    case .restartRule(let r): RecurringSheet(me: me, plan: page.recurring, mode: .restart(r), onSaved: saved)
                    case .newBucket: BucketSheet(me: me, plan: page.buckets, editing: nil, onSaved: saved)
                    case .editBucket(let b): BucketSheet(me: me, plan: page.buckets, editing: b, onSaved: saved)
                    case .newAllowance: AllowanceSheet(me: me, plan: page.buckets, existing: nil, onSaved: saved)
                    case .changeAllowance(let b): AllowanceSheet(me: me, plan: page.buckets, existing: b, onSaved: saved)
                    case .moveMoney(let b): MoveMoneySheet(me: me, bucket: b, onSaved: saved)
                    }
                }
            }
            .refreshable { await load() }
            .task { await load() }
            #if DEBUG
            .onAppear {
                if UserDefaults.standard.string(forKey: "LedgerPlan") == "calendar", path.isEmpty { path.append(CalendarRoute()) }
            }
            // `-LedgerSheet newRule|editRule|newBucket` opens a form once the page is in.
            .onChange(of: page == nil) { _, missing in
                guard !missing, sheet == nil, let page else { return }
                switch UserDefaults.standard.string(forKey: "LedgerSheet") {
                case "newRule": sheet = .newRule
                case "newBucket": sheet = .newBucket
                case "editRule": if let r = page.recurring.rules.first(where: \.mine) { sheet = .editRule(r) }
                case "newAllowance": sheet = .newAllowance
                default: break
                }
            }
            #endif
            .onChange(of: Push.shared.arrivals) { Task { await load() } }
            .onChange(of: Connectivity.shared.reconnects) { Task { await load() } }
            .onChange(of: part) { Haptics.selection() }
            .sensoryFeedback(.success, trigger: changed)
            .navigationDestination(for: CalendarRoute.self) { _ in
                CalendarScreen(me: me)
            }
            .navigationDestination(for: LedgerFilter.self) { f in
                FilteredLedgerScreen(filter: f, me: me) { path.append($0) }
            }
            .navigationDestination(for: PurchaseItem.self) { item in
                PurchaseDetailScreen(id: item.id, initial: item, me: me)
            }
            .archiveBucketDialog($archiving, plan: page?.buckets ?? .empty) { b, to in
                await archive(b, into: to)
            }
            .confirmationDialog(
                "End \(ending?.itemName ?? "this charge")?",
                isPresented: Binding(get: { ending != nil }, set: { if !$0 { ending = nil } }),
                titleVisibility: .visible, presenting: ending
            ) { rule in
                Button("End it", role: .destructive) { Task { await act("end", rule) } }
            } message: { _ in
                Text("No more charges are made. What it already cost stays in the ledger, and you can start it again later on the web.")
            }
        }
    }

    // MARK: recurring

    @ViewBuilder
    private func recurring(_ r: RecurringPlan) -> some View {
        if r.rules.isEmpty && r.past.isEmpty {
            EmptyCard(symbol: "repeat", title: "Nothing recurring yet",
                      text: "Rent, subscriptions and bills that repeat. Add them on the web and they're charged on schedule.")
        } else {
            VStack(alignment: .leading, spacing: 24) {
                if !r.rules.isEmpty { recurringHero(r) }
                ForEach(groups(r), id: \.key) { g in
                    VStack(alignment: .leading, spacing: 10) {
                        SectionHeader(title: g.label, count: g.rules.count)
                        CardStack {
                            ForEach(g.rules) { rule in ruleRow(rule, r) }
                        }
                    }
                }
                if !r.past.isEmpty { ended(r) }
            }
        }
    }

    private func recurringHero(_ r: RecurringPlan) -> some View {
        let picked = r.categoryCosts.first { $0.key == category }
        let catCount = r.categoryCosts.count
        return HeroCard(overline: picked.map { "\($0.name) · per month" } ?? "Recurring · per month", glow: accent) {
            HeroFigure(minor: picked?.monthlyMinor ?? r.monthlyTotalMinor, currency: r.currency)
            Group {
                if let picked {
                    Text("\(Format.money(picked.yearlyMinor, r.currency)) a year · \(picked.count) \(picked.count == 1 ? "charge" : "charges")")
                } else {
                    Text("\(Format.money(r.yearlyTotalMinor, r.currency)) a year · \(r.activeCount) \(r.activeCount == 1 ? "charge" : "charges") across \(catCount) \(catCount == 1 ? "category" : "categories")")
                }
            }
            .font(Typeface.body(15))
            .foregroundStyle(Palette.ink2)
            .monospacedDigit()
            .padding(.top, 4)

            if r.categoryCosts.count > 1 {
                Ribbon(parts: r.categoryCosts.map {
                    .init(id: $0.key, color: Palette.tint($0.color), minor: $0.monthlyMinor,
                          dimmed: category != nil && category != $0.key)
                })
                .padding(.top, 18)
                .animation(.easeOut(duration: 0.2), value: category)
                categoryChips(r).padding(.top, 14)
            }

            Rule().padding(.top, 16)
            let charged = picked?.chargedYearMinor ?? r.chargedYearMinor
            Button {
                var items: [URLQueryItem] = [.init(name: "from", value: r.chargedFrom), .init(name: "to", value: r.chargedTo),
                                             .init(name: "recurring", value: "1"), .init(name: "basis", value: "spend")]
                if let category { items.append(.init(name: "category", value: category)) }
                path.append(LedgerFilter(title: picked?.name ?? "Recurring charges", subtitle: "Last 12 months", items: items))
            } label: {
                HStack(alignment: .firstTextBaseline) {
                    (Text(Format.money(charged, r.currency)).font(Typeface.body(14, .semibold)).foregroundStyle(Palette.ink)
                     + Text(" actually charged in the last 12 months").font(Typeface.body(14)).foregroundStyle(Palette.ink3))
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 12)
                    Label("See charges", systemImage: "arrow.right")
                        .labelStyle(TrailingIconLabelStyle())
                        .font(Typeface.body(14, .medium))
                        .foregroundStyle(accent)
                }
                .monospacedDigit()
            }
            .buttonStyle(.plain)
            .padding(.top, 12)
        }
    }

    private func categoryChips(_ r: RecurringPlan) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip(on: category == nil) { Text("All") } action: { category = nil }
                ForEach(r.categoryCosts) { c in
                    chip(on: category == c.key) {
                        HStack(spacing: 6) {
                            Circle().fill(Palette.tint(c.color)).frame(width: 8, height: 8)
                            if let icon = c.icon { Text(icon) }
                            Text(c.name)
                            Text(Format.money(c.monthlyMinor, r.currency))
                                .foregroundStyle(category == c.key ? Palette.paper.opacity(0.7) : Palette.ink3)
                                .monospacedDigit()
                        }
                    } action: { category = category == c.key ? nil : c.key }
                }
            }
            .padding(.horizontal, 20)
        }
        .padding(.horizontal, -20)
        .sensoryFeedback(.selection, trigger: category)
    }

    private func chip<L: View>(on: Bool, @ViewBuilder label: () -> L, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(.snappy(duration: 0.2)) { action() }
        } label: {
            label()
                .font(Typeface.body(15, on ? .semibold : .regular))
                .foregroundStyle(on ? Palette.paper : Palette.ink)
                .padding(.horizontal, 14)
                .frame(minHeight: 38)
                .background(Capsule().fill(on ? Palette.ink : Palette.surface2))
                .overlay(Capsule().strokeBorder(on ? .clear : Palette.hairline, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private struct Group_: Hashable {
        let key: String
        let label: String
        let rules: [RecurringRule]
    }

    /// By cadence, the web's default grouping; paused rules trail in their own group.
    private func groups(_ r: RecurringPlan) -> [Group_] {
        let visible = r.rules.filter { category == nil || $0.categoryKey == category }
        let active = visible.filter { !$0.paused }
        var out: [Group_] = [("daily", "Daily"), ("weekly", "Weekly"), ("monthly", "Monthly"), ("yearly", "Yearly")]
            .compactMap { key, label in
                let rules = active.filter { $0.freq == key }
                return rules.isEmpty ? nil : Group_(key: key, label: label, rules: rules)
            }
        let paused = visible.filter(\.paused)
        if !paused.isEmpty { out.append(Group_(key: "paused", label: "Paused", rules: paused)) }
        return out
    }

    private func category(of rule: RecurringRule, _ r: RecurringPlan) -> RecurringPlan.Category? {
        r.categories.first { $0.id == rule.categoryKey }
    }

    private func ruleRow(_ rule: RecurringRule, _ r: RecurringPlan) -> some View {
        let cat = category(of: rule, r)
        let detail = [rule.cadence, rule.nextAt.map { "next \(Format.day($0))" }, rule.bucketName]
            .compactMap { $0 }.joined(separator: " · ")
        return Button {
            if rule.mine { sheet = .editRule(rule) }
        } label: {
            HStack(spacing: 14) {
                CategoryTile(emoji: cat?.icon, symbol: "repeat", size: 44,
                             tint: cat.map { Palette.tint($0.color) }, symbolColor: cat.map { Palette.tint($0.color) })
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(rule.itemName)
                            .font(Typeface.body(16))
                            .foregroundStyle(Palette.ink)
                            .lineLimit(1)
                        if rule.paused { StateChip(text: "Paused") }
                        if rule.awaitingCount > 0 { StateChip(text: "To confirm", color: Palette.pending, filled: true) }
                    }
                    Text(detail)
                        .font(Typeface.body(13))
                        .foregroundStyle(Palette.ink3)
                        .lineLimit(2)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(Format.money(rule.amountMinor, rule.currency))
                        .font(Typeface.body(16, .semibold))
                        .foregroundStyle(Palette.ink)
                    if rule.monthlyMinor != rule.amountMinor {
                        Text("~\(Format.money(rule.monthlyMinor, rule.currency))/mo")
                            .font(Typeface.body(12))
                            .foregroundStyle(Palette.ink3)
                    }
                }
                .monospacedDigit()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)
            .opacity(rule.paused ? 0.7 : 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
        .contextMenu {
            if rule.mine {
                Button { sheet = .editRule(rule) } label: { Label("Edit", systemImage: "pencil") }
                if rule.paused {
                    Button { Task { await act("resume", rule) } } label: { Label("Resume", systemImage: "play") }
                } else {
                    Button { Task { await act("pause", rule) } } label: { Label("Pause", systemImage: "pause") }
                }
                Button(role: .destructive) { ending = rule } label: { Label("End…", systemImage: "stop.circle") }
                Divider()
            }
            Button {
                path.append(LedgerFilter(title: rule.itemName, subtitle: "Charges", items: [
                    .init(name: "q", value: rule.itemName), .init(name: "recurring", value: "1")]))
            } label: { Label("Show charges", systemImage: "list.bullet") }
            Button {
                UIPasteboard.general.string = "\(rule.itemName) · \(Format.money(rule.amountMinor, rule.currency)) · \(rule.cadence)"
                Haptics.tap()
            } label: { Label("Copy", systemImage: "doc.on.doc") }
        }
    }

    private func ended(_ r: RecurringPlan) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(.snappy(duration: 0.24)) { showEnded.toggle() }
            } label: {
                SectionHeader(title: "Ended", count: r.past.count) {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Palette.ink3)
                        .rotationEffect(.degrees(showEnded ? 180 : 0))
                        .padding(.trailing, 6)
                }
            }
            .buttonStyle(.plain)
            .sensoryFeedback(.selection, trigger: showEnded)

            if showEnded {
                CardStack {
                    ForEach(r.past) { rule in
                        let cat = category(of: rule, r)
                        HStack(spacing: 14) {
                            CategoryTile(emoji: cat?.icon, symbol: "repeat", size: 44)
                                .saturation(0)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(rule.itemName).font(Typeface.body(16)).foregroundStyle(Palette.ink2)
                                Text([rule.cadence, rule.endedAt.map { "ended \(Format.day($0))" }]
                                    .compactMap { $0 }.joined(separator: " · "))
                                    .font(Typeface.body(13))
                                    .foregroundStyle(Palette.ink3)
                            }
                            Spacer(minLength: 8)
                            VStack(alignment: .trailing, spacing: 2) {
                                Text(Format.money(rule.lifetimeMinor ?? 0, rule.currency))
                                    .font(Typeface.body(16, .semibold))
                                    .foregroundStyle(Palette.ink2)
                                let n = rule.chargeCount ?? 0
                                Text("over \(n) \(n == 1 ? "charge" : "charges")")
                                    .font(Typeface.body(12))
                                    .foregroundStyle(Palette.ink3)
                            }
                            .monospacedDigit()
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 13)
                        .contentShape(Rectangle())
                        .onTapGesture { if rule.mine { sheet = .restartRule(rule) } }
                        .contextMenu {
                            if rule.mine {
                                Button { sheet = .restartRule(rule) } label: {
                                    Label("Start again…", systemImage: "arrow.clockwise")
                                }
                            }
                            Button {
                                path.append(LedgerFilter(title: rule.itemName, subtitle: "Charges", items: [
                                    .init(name: "q", value: rule.itemName), .init(name: "recurring", value: "1")]))
                            } label: { Label("Show charges", systemImage: "list.bullet") }
                        }
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    // MARK: buckets

    @ViewBuilder
    private func buckets(_ b: BucketsPlan) -> some View {
        let regular = b.buckets.filter { !$0.isAllowance }
        let allowances = b.buckets.filter(\.isAllowance)
        VStack(alignment: .leading, spacing: 24) {
            if b.buckets.isEmpty && (b.archivedMinor ?? 0) == 0 {
                EmptyCard(symbol: "wallet.bifold", title: "No buckets yet",
                          text: "Set money aside on a schedule for something specific, like a trip or an emergency fund.",
                          action: ("New Bucket", { sheet = .newBucket }))
            } else {
                bucketsHero(b)
            }
            if !regular.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    SectionHeader(title: "Buckets", count: regular.count)
                    CardStack { ForEach(regular) { bucketRow($0, b) } }
                }
            }
            if !allowances.isEmpty || b.isOwner {
                VStack(alignment: .leading, spacing: 10) {
                    SectionHeader(title: "Allowances", count: allowances.isEmpty ? nil : allowances.count)
                    if allowances.isEmpty {
                        Text("Give someone a set amount to spend on their own, topped up on a schedule. Overages must be approved by an owner.")
                            .font(Typeface.body(14))
                            .foregroundStyle(Palette.ink3)
                            .padding(.horizontal, 4)
                    } else {
                        CardStack { ForEach(allowances) { bucketRow($0, b) } }
                    }
                    // Like Add Budget: the list ends with the way to add to it.
                    if b.isOwner && !b.withoutAllowance.isEmpty {
                        Button { sheet = .newAllowance } label: {
                            Label("Add Allowance", systemImage: "plus.circle.fill")
                                .font(Typeface.body(16, .medium))
                                .foregroundStyle(accent)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, 10)
                                .padding(.horizontal, 4)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(RowPressStyle())
                    }
                }
            }
            if let archived = b.archived, !archived.isEmpty {
                archivedSection(archived)
            }
        }
    }

    /// Archived buckets, put away rather than gone: their money still counts
    /// above, and each can come back (paused) by whoever owns it.
    private func archivedSection(_ archived: [BucketsPlan.ArchivedBucket]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(.snappy(duration: 0.24)) { showArchived.toggle() }
            } label: {
                HStack(spacing: 8) {
                    Overline(text: "Archived")
                    Spacer()
                    Text("\(archived.count)")
                        .font(Typeface.body(14))
                        .monospacedDigit()
                        .foregroundStyle(Palette.ink3)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Palette.ink4)
                        .rotationEffect(.degrees(showArchived ? 90 : 0))
                }
                .padding(.horizontal, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Archived buckets, \(archived.count)")
            .accessibilityValue(showArchived ? "Shown" : "Hidden")
            .sensoryFeedback(.selection, trigger: showArchived)

            if showArchived {
                CardStack {
                    ForEach(archived) { a in archivedRow(a) }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
                Text("A restored bucket comes back paused. Resume it to start setting money aside again.")
                    .font(Typeface.body(12))
                    .foregroundStyle(Palette.ink3)
                    .padding(.horizontal, 4)
            }
        }
    }

    private func archivedRow(_ a: BucketsPlan.ArchivedBucket) -> some View {
        let tint = a.color.flatMap { UIColor(hexString: $0) }.map { Color($0) } ?? Palette.ink4
        return HStack(spacing: 14) {
            CategoryTile(emoji: nil, symbol: "archivebox", size: 40, tint: tint, symbolColor: tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(a.name).font(Typeface.body(16)).foregroundStyle(Palette.ink2).lineLimit(1)
                if !a.mine, let who = a.memberName {
                    Text("\(who)'s").font(Typeface.body(13)).foregroundStyle(Palette.ink3)
                }
            }
            Spacer(minLength: 8)
            Text(Format.money(a.balanceMinor, a.currency))
                .font(Typeface.body(15))
                .monospacedDigit()
                .foregroundStyle(Palette.ink3)
            if a.mine {
                Button("Restore") { Task { await restore(a) } }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)
                    .tint(accent)
                    .font(Typeface.body(14, .medium))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .contextMenu {
            if a.mine {
                Button { Task { await restore(a) } } label: {
                    Label("Restore", systemImage: "arrow.uturn.backward")
                }
            }
        }
    }

    private func restore(_ a: BucketsPlan.ArchivedBucket) async {
        guard let api = session.api else { return }
        do {
            try await api.act("buckets", "restore", ["bucketId": a.id])
            Haptics.success()
            changed += 1
            await load()
        } catch {
            Haptics.error()
            session.handle(error)
            errorText = error.localizedDescription
        }
    }

    private func bucketsHero(_ b: BucketsPlan) -> some View {
        let accruing = b.buckets.filter { $0.status == "active" && $0.amountMinor > 0 }
        let monthly = accruing.reduce(0) { $0 + $1.monthlyMinor }
        let overdrawn = b.buckets.filter { $0.balanceMinor < 0 }
        return HeroCard(overline: "Set aside · on hand", glow: accent) {
            HeroFigure(minor: b.onHandMinor, currency: b.currency)
            Group {
                if monthly > 0 {
                    Text("+\(Format.money(monthly, b.currency)) a month into \(accruing.count) \(accruing.count == 1 ? "bucket" : "buckets")")
                        .foregroundStyle(Palette.ink2)
                } else {
                    Text("Nothing set aside on a schedule right now").foregroundStyle(Palette.ink2)
                }
                Text("\(Format.money(b.lifetimeSavedMinor, b.currency)) saved over time").foregroundStyle(Palette.ink3)
            }
            .font(Typeface.body(15))
            .monospacedDigit()
            .padding(.top, 2)

            let archived = b.archivedMinor ?? 0
            if b.buckets.count + (archived > 0 ? 1 : 0) > 1 {
                Ribbon(parts: b.buckets.map { .init(id: $0.id, color: color(of: $0), minor: $0.balanceMinor) }
                       + (archived > 0 ? [.init(id: "archived", color: Palette.ink4, minor: archived)] : []))
                    .padding(.top, 18)
            }
            // Archiving stops a bucket; it doesn't spend what's in it.
            if archived != 0 {
                Text("\(Format.money(archived, b.currency)) of this is in archived buckets.")
                    .font(Typeface.body(13))
                    .foregroundStyle(Palette.ink3)
                    .padding(.top, 10)
            }
            if !overdrawn.isEmpty {
                Rule().padding(.top, 14)
                Text(overdrawn.count == 1
                     ? "\(overdrawn[0].name) is overdrawn by \(Format.money(-overdrawn[0].balanceMinor, b.currency))."
                     : "\(overdrawn.count) buckets are overdrawn.")
                    .font(Typeface.body(13))
                    .foregroundStyle(Palette.pending)
                    .padding(.top, 10)
            }
        }
    }

    private func color(of b: Bucket) -> Color {
        b.color.flatMap { UIColor(hexString: $0) }.map { Color($0) } ?? accent
    }

    private func bucketRow(_ b: Bucket, _ plan: BucketsPlan) -> some View {
        let c = color(of: b)
        return Button {
            if b.mine { sheet = .editBucket(b) } else if b.isAllowance && plan.isOwner { sheet = .changeAllowance(b) }
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 14) {
                    Circle()
                        .fill(c.opacity(0.2))
                        .overlay { if let icon = b.icon, !icon.isEmpty { Text(icon).font(.system(size: 18)) } else { Circle().fill(c).frame(width: 16, height: 16) } }
                        .frame(width: 44, height: 44)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(b.name).font(Typeface.body(16)).foregroundStyle(Palette.ink).lineLimit(1)
                            if b.status == "paused" { StateChip(text: "Paused") }
                            if let scope = plan.scopeLabel(b), !b.isAllowance { StateChip(text: scope) }
                            if b.balanceMinor < 0 { StateChip(text: "Overdrawn", color: Palette.pending, filled: true) }
                        }
                        Text(cadenceLine(b))
                            .font(Typeface.body(13))
                            .foregroundStyle(Palette.ink3)
                            .lineLimit(2)
                    }
                    Spacer(minLength: 8)
                    Text(Format.money(b.balanceMinor, b.currency))
                        .font(Typeface.body(16, .semibold))
                        .monospacedDigit()
                        .foregroundStyle(b.balanceMinor < 0 ? Palette.pending : Palette.ink)
                }
                if let goal = b.goalCapMinor, goal > 0 {
                    let share = min(1, max(0, Double(b.balanceMinor) / Double(goal)))
                    VStack(spacing: 4) {
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Palette.surface2)
                                Capsule().fill(c).frame(width: geo.size.width * share)
                            }
                        }
                        .frame(height: 6)
                        HStack {
                            Text("\(Int((share * 100).rounded()))% of \(Format.money(goal, b.currency))")
                            Spacer()
                            if let who = b.memberName { Text(who) }
                        }
                        .font(Typeface.body(12))
                        .monospacedDigit()
                        .foregroundStyle(Palette.ink3)
                    }
                    .padding(.leading, 58)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)
            .opacity(b.status == "paused" ? 0.7 : 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
        .contextMenu {
            if b.isAllowance && plan.isOwner && !b.mine {
                Button { sheet = .changeAllowance(b) } label: { Label("Change allowance…", systemImage: "slider.horizontal.3") }
                Divider()
            }
            if b.mine {
                Button { sheet = .moveMoney(b) } label: { Label("Move money…", systemImage: "arrow.left.arrow.right") }
                Button { sheet = .editBucket(b) } label: { Label("Edit", systemImage: "pencil") }
                if b.status == "paused" {
                    Button { Task { await bucketAct("resume", b) } } label: { Label("Resume", systemImage: "play") }
                } else {
                    Button { Task { await bucketAct("pause", b) } } label: { Label("Pause", systemImage: "pause") }
                }
                if !b.isAllowance {
                    Button(role: .destructive) { archiving = b } label: { Label("Archive…", systemImage: "archivebox") }
                }
                Divider()
            }
            Button {
                UIPasteboard.general.string = "\(b.name): \(Format.money(b.balanceMinor, b.currency))"
                Haptics.tap()
            } label: { Label("Copy balance", systemImage: "doc.on.doc") }
        }
    }

    /// "+$400.00 · every month on the 1st · next Aug 1", as the web words it.
    private func cadenceLine(_ b: Bucket) -> String {
        let cadence = b.cadence.isEmpty ? "" : b.cadence.prefix(1).lowercased() + b.cadence.dropFirst()
        var line = "+\(Format.money(b.amountMinor, b.currency))\(cadence.isEmpty ? "" : " · \(cadence)")"
        if let next = b.nextAccrualAt {
            line += " · \(b.everAccrued ? "next" : "first") \(next <= .now ? "due now" : Format.day(next))"
        }
        return line
    }

    // MARK: data

    private func load() async {
        guard let api = session.api else { return }
        do {
            let next: PlanPage = try await api.get("plan")
            withAnimation(.easeOut(duration: 0.2)) { page = next }
            errorText = nil
        } catch is CancellationError {
        } catch {
            session.handle(error)
            errorText = error.localizedDescription
        }
    }

    private func saved() {
        changed += 1
        Task { await load() }
    }

    private func archive(_ b: Bucket, into to: Bucket?) async {
        guard let api = session.api else { return }
        do {
            var fields = ["bucketId": b.id]
            if let to { fields["transferTo"] = to.id }
            try await api.act("buckets", "archive", fields)
            Haptics.warning()
            changed += 1
            await load()
        } catch {
            Haptics.error()
            session.handle(error)
            errorText = error.localizedDescription
        }
    }

    private func bucketAct(_ action: String, _ b: Bucket) async {
        guard let api = session.api else { return }
        do {
            try await api.act("buckets", action, ["bucketId": b.id])
            changed += 1
            await load()
        } catch {
            Haptics.error()
            session.handle(error)
            errorText = error.localizedDescription
        }
    }

    private func act(_ action: String, _ rule: RecurringRule) async {
        guard let api = session.api else { return }
        do {
            try await api.act("plan", action, ["ruleId": rule.id])
            changed += 1
            await load()
        } catch {
            Haptics.error()
            session.handle(error)
            errorText = error.localizedDescription
        }
    }
}

struct CalendarRoute: Hashable {}

/// "See charges →": the arrow after the words.
struct TrailingIconLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.title
            configuration.icon.imageScale(.small)
        }
    }
}

/// A page with nothing on it yet says what would go there.
struct EmptyCard: View {
    let symbol: String
    let title: String
    let text: String
    /// The one thing to do about it, as the empty states in Apple's own apps offer.
    var action: (String, () -> Void)? = nil
    @Environment(\.ledgerAccent) private var accent

    var body: some View {
        VStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(accent.opacity(0.16))
                .overlay(Image(systemName: symbol).font(.system(size: 26)).foregroundStyle(accent))
                .frame(width: 64, height: 64)
                .padding(.bottom, 6)
            Text(title).font(Typeface.body(18, .semibold)).foregroundStyle(Palette.ink)
            Text(text)
                .font(Typeface.body(15))
                .foregroundStyle(Palette.ink3)
                .multilineTextAlignment(.center)
            if let action {
                Button(action.0, action: action.1)
                    .buttonStyle(.glassProminent)
                    .font(Typeface.body(16, .semibold))
                    .padding(.top, 10)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 40)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(Palette.surface)
                .shadow(color: Palette.ink.opacity(0.05), radius: 10, y: 4)
        )
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Palette.hairline))
    }
}

extension APIClient {
    /// Run one of a web page's form actions through the API.
    func act(_ path: String, _ action: String, _ fields: [String: String]) async throws {
        try await act(path, action, fields: fields.mapValues { .one($0) })
    }

    func act(_ path: String, _ action: String, fields: [String: FormValue]) async throws {
        let _: ActionOK = try await post(path, json: FormAction(action: action, fields: fields))
    }
}
