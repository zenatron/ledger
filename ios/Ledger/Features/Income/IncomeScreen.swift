import SwiftUI

/// What comes in: the monthly sources, the one-offs still to arrive, and
/// (folded away) what already did. Hold your own entry to edit or remove it.
struct IncomeScreen: View {
    let me: Me

    @Environment(Session.self) private var session
    @State private var page: IncomePage?
    @State private var errorText: String?
    @State private var showPast = false
    @State private var composing = false
    @State private var editing: IncomeEntry?
    @State private var removing: IncomeEntry?
    @State private var changed = 0

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if let page {
                        content(page)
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
                .padding(.top, 4)
                .padding(.bottom, 32)
            }
            .paperBackground()
            .navigationTitle("Income")
            .navigationSubtitle(me.workspace.name)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { HarmonyButton() }
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
                ToolbarItem(placement: .topBarTrailing) {
                    Button { composing = true } label: { Image(systemName: "plus") }
                        .buttonStyle(.glassProminent)
                        .accessibilityLabel("New income")
                }
            }
            .refreshable { await load() }
            .task { await load() }
            .onChange(of: Push.shared.arrivals) { Task { await load() } }
            .onChange(of: Connectivity.shared.reconnects) { Task { await load() } }
            .sheet(isPresented: $composing) {
                IncomeSheet(me: me, editing: nil) { Task { await load() } }
            }
            .sheet(item: $editing) { entry in
                IncomeSheet(me: me, editing: entry) { Task { await load() } }
            }
            .confirmationDialog(
                "Remove \(removing?.source ?? "this income")?",
                isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                titleVisibility: .visible, presenting: removing
            ) { entry in
                Button("Remove", role: .destructive) { Task { await remove(entry) } }
            } message: { entry in
                Text(entry.recurring ? "It stops counting toward every month, past and future." : "It no longer counts toward the month it arrived in.")
            }
            .sensoryFeedback(.success, trigger: changed)
        }
    }

    // MARK: content

    @ViewBuilder
    private func content(_ p: IncomePage) -> some View {
        let current = p.entries.filter { !$0.past }.sorted {
            $0.recurring != $1.recurring ? $0.recurring : $0.receivedAt < $1.receivedAt
        }
        let past = p.entries.filter(\.past).sorted { $0.receivedAt > $1.receivedAt }

        if p.entries.isEmpty {
            EmptyCard(symbol: "dollarsign.circle", title: "No income yet",
                      text: "Add a salary or a one-off and Safe to Spend starts counting it.")
        } else {
            hero(p, current: current)
        }
        if !current.isEmpty {
            CardStack { ForEach(current) { row($0) } }
        }
        if !past.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Button {
                    withAnimation(.snappy(duration: 0.24)) { showPast.toggle() }
                } label: {
                    // The disclosure reads as iOS's does: the count, then a chevron that turns.
                    HStack(spacing: 8) {
                        Overline(text: "Past income")
                        Spacer()
                        Text("\(past.count)")
                            .font(Typeface.body(14))
                            .monospacedDigit()
                            .foregroundStyle(Palette.ink3)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Palette.ink4)
                            .rotationEffect(.degrees(showPast ? 90 : 0))
                    }
                    .padding(.horizontal, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Past income, \(past.count)")
                .accessibilityValue(showPast ? "Shown" : "Hidden")
                .sensoryFeedback(.selection, trigger: showPast)
                if showPast {
                    CardStack { ForEach(past) { row($0) } }
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
        }
    }

    private struct Person: Identifiable {
        let id: String
        let name: String
        let minor: Int
    }

    private func hero(_ p: IncomePage, current: [IncomeEntry]) -> some View {
        let monthly = current.filter(\.recurring)
        let total = monthly.reduce(0) { $0 + $1.amountMinor }
        let people = Dictionary(grouping: monthly, by: \.memberId)
            .map { Person(id: $0.key, name: $0.value[0].memberName, minor: $0.value.reduce(0) { $0 + $1.amountMinor }) }
            .sorted { $0.minor > $1.minor }
        let shade = { (i: Int) in Palette.approve.opacity(Double(max(35, 100 - i * 22)) / 100) }

        return HeroCard(overline: "Income · per month", glow: Palette.approve) {
            HeroFigure(minor: total, currency: p.currency)
            Text("\(Format.money(total * 12, p.currency)) a year · \(monthly.count) \(monthly.count == 1 ? "source" : "sources") from \(people.count) \(people.count == 1 ? "person" : "people")")
                .font(Typeface.body(15))
                .foregroundStyle(Palette.ink2)
                .monospacedDigit()
                .padding(.top, 4)

            if !people.isEmpty {
                Ribbon(parts: people.enumerated().map { i, person in .init(id: person.id, color: shade(i), minor: person.minor) })
                    .padding(.top, 18)
                FlowRow(spacing: 16) {
                    ForEach(Array(people.enumerated()), id: \.element.id) { i, person in
                        HStack(spacing: 6) {
                            Circle().fill(shade(i)).frame(width: 8, height: 8)
                            Text(person.name).foregroundStyle(Palette.ink2)
                            Text(Format.money(person.minor, p.currency)).foregroundStyle(Palette.ink3)
                        }
                        .font(Typeface.body(14))
                        .monospacedDigit()
                    }
                }
                .padding(.top, 12)
            }

            if p.oneOffYearMinor > 0 {
                Rule().padding(.top, 16)
                (Text("+\(Format.money(p.oneOffYearMinor, p.currency))").font(Typeface.body(14, .semibold)).foregroundStyle(Palette.ink)
                 + Text(" more in one-offs over the last 12 months").font(Typeface.body(14)).foregroundStyle(Palette.ink3))
                    .monospacedDigit()
                    .padding(.top, 12)
            }
        }
    }

    private func row(_ e: IncomeEntry) -> some View {
        let when = e.cadence ?? Format.day(e.receivedAt)
        return Button {
            guard e.mine else { return }
            editing = e
        } label: {
            HStack(spacing: 14) {
                CategoryTile(emoji: nil, symbol: "arrow.up.right", size: 44,
                             tint: e.past ? nil : Palette.approve, symbolColor: e.past ? Palette.ink3 : Palette.approve)
                VStack(alignment: .leading, spacing: 3) {
                    Text(e.source)
                        .font(Typeface.body(16))
                        .foregroundStyle(e.past ? Palette.ink2 : Palette.ink)
                        .lineLimit(1)
                    Text("\(e.memberName) · \(when)")
                        .font(Typeface.body(13))
                        .foregroundStyle(Palette.ink3)
                        .lineLimit(2)
                }
                Spacer(minLength: 8)
                Text("+" + Format.money(e.amountMinor, e.currency))
                    .font(Typeface.body(16, .semibold))
                    .monospacedDigit()
                    .foregroundStyle(e.past ? Palette.ink2 : Palette.approve)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
        .contextMenu {
            if e.mine {
                Button { editing = e } label: { Label("Edit", systemImage: "pencil") }
                Button(role: .destructive) { removing = e } label: { Label("Remove…", systemImage: "trash") }
                Divider()
            }
            Button {
                UIPasteboard.general.string = "\(e.source): \(Format.money(e.amountMinor, e.currency))"
                Haptics.tap()
            } label: { Label("Copy", systemImage: "doc.on.doc") }
        }
        .accessibilityHint(e.mine ? "Opens the entry to edit" : "")
    }

    // MARK: data

    private func load() async {
        guard let api = session.api else { return }
        do {
            let next: IncomePage = try await api.get("income")
            withAnimation(.easeOut(duration: 0.2)) { page = next }
            errorText = nil
        } catch is CancellationError {
        } catch {
            session.handle(error)
            errorText = error.localizedDescription
        }
    }

    private func remove(_ e: IncomeEntry) async {
        guard let api = session.api else { return }
        do {
            try await api.act("income", "remove", ["incomeId": e.id])
            changed += 1
            await load()
        } catch {
            Haptics.error()
            session.handle(error)
            errorText = error.localizedDescription
        }
    }
}

/// Lays children out left to right, wrapping onto new lines: a legend.
struct FlowRow: Layout {
    var spacing: CGFloat = 12
    var lineSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0 && x + s.width > width { y += line + lineSpacing; x = 0; line = 0 }
            x += s.width + spacing
            line = max(line, s.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: min(widest, width), height: y + line)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, line: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > bounds.minX && x + s.width > bounds.maxX { y += line + lineSpacing; x = bounds.minX; line = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing
            line = max(line, s.height)
        }
    }
}
