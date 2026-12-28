import SwiftUI

/// The month as a printed statement: what came in, what went out, what was
/// set aside, the net, Harmony's read, where it went, and the register. The
/// web's Statement page; on the phone it also shares as a PDF.
struct StatementScreen: View {
    let me: Me
    var onShow: (LedgerFilter) -> Void = { _ in }
    var onOpen: (PurchaseItem) -> Void = { _ in }

    @Environment(Session.self) private var session
    @Environment(\.ledgerAccent) private var accent
    @State private var month: String?
    @State private var data: MonthStatement?
    @State private var errorText: String?
    @State private var pdf: URL?

    init(me: Me, month: String? = nil, onShow: @escaping (LedgerFilter) -> Void = { _ in },
         onOpen: @escaping (PurchaseItem) -> Void = { _ in }) {
        self.me = me
        self.onShow = onShow
        self.onOpen = onOpen
        _month = State(initialValue: month)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let d = data {
                    StatementBody(statement: d, accent: accent, interactive: true, onOpen: onOpen)
                        .modifier(ClippedSheets())
                    footer(d).padding(.top, 24)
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
        .navigationTitle(data?.label ?? "Statement")
        .navigationSubtitle(data.map { $0.isPartial ? "In progress" : "Monthly statement" } ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { step(data?.prevMonth, enabled: data?.hasPrev) } label: { Image(systemName: "chevron.left") }
                    .disabled(data?.hasPrev != true)
                    .accessibilityLabel("Previous month")
                Button { step(data?.nextMonth, enabled: data?.hasNext) } label: { Image(systemName: "chevron.right") }
                    .disabled(data?.hasNext != true)
                    .accessibilityLabel("Next month")
            }
            ToolbarSpacer(.fixed, placement: .topBarTrailing)
            ToolbarItem(placement: .topBarTrailing) {
                if let pdf {
                    ShareLink(item: pdf) { Image(systemName: "square.and.arrow.up") }
                        .accessibilityLabel("Share as PDF")
                }
            }
        }
        .task(id: month) { await load() }
        .onChange(of: Connectivity.shared.reconnects) { Task { await load() } }
        .pullToRefresh { _ in await load() }
    }

    private func step(_ to: String?, enabled: Bool?) {
        guard enabled == true, let to else { Haptics.warning(); return }
        Haptics.selection()
        month = to
    }

    private func footer(_ d: MonthStatement) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Rule()
            Text("\(d.figures.txCount) \(d.figures.txCount == 1 ? "purchase" : "purchases") recorded, through \(d.asOf). Figures reflect what you can see: sealed purchases appear only to those they're shared with.")
                .font(Typeface.body(13))
                .foregroundStyle(Palette.ink3)
            Button {
                onShow(LedgerFilter(title: d.label, subtitle: "Statement", items: [
                    .init(name: "from", value: d.rangeFrom), .init(name: "to", value: d.rangeTo),
                    .init(name: "basis", value: "spend")]))
            } label: {
                Text("Open the full ledger for \(d.label)")
                    .font(Typeface.body(14, .medium))
                    .foregroundStyle(accent)
            }
            .buttonStyle(.plain)
        }
    }

    private func load() async {
        guard let api = session.api else { return }
        do {
            let next: MonthStatement = try await api.get("statement", query: month.map { [.init(name: "month", value: $0)] } ?? [])
            withAnimation(.easeOut(duration: 0.2)) { data = next }
            errorText = nil
            pdf = render(next)
        } catch is CancellationError {
        } catch {
            session.handle(error)
            errorText = error.localizedDescription
        }
    }

    /// The statement on US Letter, for Share → Save to Files, Print or Mail.
    private func render(_ d: MonthStatement) -> URL? {
        let page = StatementBody(statement: d, accent: accent, interactive: false, onOpen: { _ in })
            .padding(40)
            .frame(width: 612)
            .background(Color.white)
            .environment(\.colorScheme, .light)
        let renderer = ImageRenderer(content: page)
        renderer.proposedSize = .init(width: 612, height: nil)
        let url = FileManager.default.temporaryDirectory
            .appending(path: "\(d.workspace.name) – \(d.label).pdf".replacingOccurrences(of: "/", with: "-"))
        var ok = false
        renderer.render { size, draw in
            var box = CGRect(origin: .zero, size: CGSize(width: 612, height: max(size.height, 792)))
            guard let ctx = CGContext(url as CFURL, mediaBox: &box, nil) else { return }
            ctx.beginPDFPage(nil)
            draw(ctx)
            ctx.endPDFPage()
            ctx.closePDF()
            ok = true
        }
        return ok ? url : nil
    }
}

/// The statement's leaves of paper, held at the head in a chrome clip.
private struct ClippedSheets: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 18)
            .padding(.top, 44)
            .padding(.bottom, 24)
            .background {
                ZStack {
                    // The pages behind, never quite squared up.
                    leaf.rotationEffect(.degrees(0.5), anchor: .top).offset(y: 7)
                    leaf.rotationEffect(.degrees(-0.4), anchor: .top).offset(y: 3)
                    leaf
                }
                .accessibilityHidden(true)
            }
            .overlay(alignment: .top) {
                Image("act-clip")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 124)
                    .offset(y: -34)
                    .shadow(color: .black.opacity(0.25), radius: 3, y: 2)
                    .accessibilityHidden(true)
            }
            .padding(.top, 34)
            .padding(.horizontal, -6)
    }

    private var leaf: some View {
        Rectangle()
            .fill(Palette.surface)
            .overlay(Rectangle().strokeBorder(Palette.hairline))
            .shadow(color: .black.opacity(0.1), radius: 5, y: 2)
    }
}

/// The statement itself, shared by the screen and its PDF.
private struct StatementBody: View {
    let statement: MonthStatement
    let accent: Color
    let interactive: Bool
    let onOpen: (PurchaseItem) -> Void

    private var d: MonthStatement { statement }
    private var currency: String { d.workspace.currency }

    private var toneColor: Color {
        switch d.narration.tone {
        case "saved": Palette.approve
        case "over": Palette.deny
        case "budget": Palette.pending
        default: Palette.ink
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Overline(text: "Monthly statement")
            Text(d.workspace.name)
                .font(Typeface.display(30))
                .foregroundStyle(Palette.ink)
                .padding(.top, 2)
            // A fact to a line, so no date is broken across two.
            VStack(alignment: .leading, spacing: 0) {
                Text(d.isPartial ? "\(d.label), through \(whole(d.asOf))" : d.label)
                Text("Generated \(whole(d.generatedAt))")
            }
            .font(Typeface.body(15))
            .foregroundStyle(Palette.ink2)
            .padding(.top, 2)

            Rule(strong: true).padding(.top, 20)
            figureRow("Income", d.figures.incomeMinor, sign: "+")
            figureRow("Spending", d.figures.spentMinor, sign: "−")
            figureRow("Set aside", d.figures.savingsMinor, sign: "−")
            Rule(strong: true).padding(.top, 2)
            Rule(strong: true).padding(.top, 2)
            HStack(alignment: .firstTextBaseline) {
                Overline(text: "Net position", color: toneColor)
                Spacer()
                Text((d.summary.netMinor > 0 ? "+" : d.summary.netMinor < 0 ? "−" : "") + Format.money(abs(d.summary.netMinor), currency))
                    .font(Typeface.display(34))
                    .monospacedDigit()
                    .foregroundStyle(toneColor)
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
            }
            .padding(.top, 16)
            Text(d.narration.lead)
                .font(Typeface.body(15))
                .foregroundStyle(toneColor)
                .padding(.top, 8)

            if !d.narration.notes.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Label {
                        Text("Harmony's read").foregroundStyle(Palette.ink3)
                    } icon: {
                        HarmonyFace(size: 24)
                    }
                    .font(Typeface.body(12, .semibold))
                    .textCase(.uppercase)
                    .tracking(1.6)
                    ForEach(d.narration.notes, id: \.self) { note in
                        Text(note).font(Typeface.body(15)).foregroundStyle(Palette.ink)
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(Rectangle().strokeBorder(Palette.hairlineStrong))
                .padding(.top, 20)
            }

            if !d.categories.isEmpty { categories.padding(.top, 28) }
            if d.members.count > 1 { members.padding(.top, 28) }
            if !d.transactions.isEmpty { register.padding(.top, 28) }
        }
    }

    private func whole(_ date: String) -> String { date.replacingOccurrences(of: " ", with: "\u{a0}") }

    private func figureRow(_ label: String, _ minor: Int, sign: String) -> some View {
        VStack(spacing: 0) {
            HStack {
                Overline(text: label)
                Spacer()
                Text((minor == 0 ? "" : sign) + Format.money(minor, currency))
                    .font(Typeface.body(18, .semibold))
                    .monospacedDigit()
                    .foregroundStyle(Palette.ink)
            }
            .padding(.vertical, 14)
            Rule()
        }
    }

    private var categories: some View {
        let total = max(1, d.categories.reduce(0) { $0 + $1.totalMinor })
        return VStack(alignment: .leading, spacing: 10) {
            Overline(text: "Spending by category")
            VStack(spacing: 0) {
                Rule(strong: true)
                ForEach(d.categories) { c in
                    let share = Double(c.totalMinor) / Double(total)
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text([c.icon?.inColour, c.name].compactMap { $0 }.joined(separator: " "))
                                .font(Typeface.body(16))
                                .foregroundStyle(Palette.ink)
                            Spacer()
                            Text(Format.money(c.totalMinor, currency))
                                .font(Typeface.body(16, .medium))
                                .foregroundStyle(Palette.ink)
                            Text("\(Int((share * 100).rounded()))%")
                                .font(Typeface.body(14))
                                .foregroundStyle(Palette.ink3)
                                .frame(width: 44, alignment: .trailing)
                        }
                        .monospacedDigit()
                        GeometryReader { geo in
                            Capsule().fill(Palette.tint(c.color)).frame(width: max(4, geo.size.width * share))
                        }
                        .frame(height: 3)
                    }
                    .padding(.vertical, 10)
                    Rule()
                }
            }
        }
    }

    private var members: some View {
        VStack(alignment: .leading, spacing: 10) {
            Overline(text: "By person")
            VStack(spacing: 0) {
                Rule(strong: true)
                ForEach(d.members) { m in
                    HStack {
                        Text(m.name).font(Typeface.body(16)).foregroundStyle(Palette.ink)
                        Spacer()
                        Text(Format.money(m.totalMinor, currency))
                            .font(Typeface.body(16, .medium))
                            .monospacedDigit()
                            .foregroundStyle(Palette.ink)
                    }
                    .padding(.vertical, 10)
                    Rule()
                }
            }
        }
    }

    /// The register, a week to a block, as the web prints it.
    private var register: some View {
        let weeks = Dictionary(grouping: d.transactions) { weekStart($0.at) }.sorted { $0.key < $1.key }
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Overline(text: "Transaction register")
                Spacer()
                Text("\(d.transactions.count) \(d.transactions.count == 1 ? "purchase" : "purchases")")
                    .font(Typeface.body(13))
                    .foregroundStyle(Palette.ink3)
            }
            ForEach(weeks, id: \.key) { start, items in
                VStack(spacing: 0) {
                    HStack {
                        Text("Week of \(start.formatted(.dateTime.month(.abbreviated).day()))")
                            .font(Typeface.body(14, .semibold))
                        Spacer()
                        Text(Format.money(items.reduce(0) { $0 + $1.amountMinor }, currency))
                            .font(Typeface.body(14, .semibold))
                            .monospacedDigit()
                    }
                    .foregroundStyle(Palette.ink)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 8)
                    .background(Palette.surface2)
                    ForEach(items.sorted { $0.at < $1.at }) { item in
                        Rule()
                        if interactive {
                            Button { onOpen(item) } label: { registerRow(item) }.buttonStyle(RowPressStyle())
                        } else {
                            registerRow(item)
                        }
                    }
                }
                .overlay(alignment: .bottom) { Rule(strong: true) }
            }
        }
    }

    private func registerRow(_ item: PurchaseItem) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 3) {
                Text(item.itemName).font(Typeface.body(16)).foregroundStyle(Palette.ink)
                Text([Format.day(item.at), item.category.flatMap { c in c.name.map { [c.icon?.inColour, $0].compactMap { $0 }.joined(separator: " ") } },
                      item.requester.name, item.merchantName].compactMap { $0 }.joined(separator: " · "))
                    .font(Typeface.body(13))
                    .foregroundStyle(Palette.ink3)
            }
            Spacer()
            Text(Format.money(item.amountMinor, item.currency))
                .font(Typeface.body(16, .semibold))
                .monospacedDigit()
                .foregroundStyle(Palette.ink)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
    }

    private func weekStart(_ date: Date) -> Date {
        var cal = Calendar(identifier: .gregorian)
        cal.firstWeekday = 1
        return cal.dateInterval(of: .weekOfYear, for: date)?.start ?? date
    }
}

nonisolated struct MonthStatement: Decodable, Sendable {
    struct Figures: Decodable, Sendable {
        let spentMinor: Int
        let prevSpentMinor: Int
        let incomeMinor: Int
        let savingsMinor: Int
        let txCount: Int
    }
    struct Summary: Decodable, Sendable {
        let netMinor: Int
        let status: String
    }
    struct Narration: Decodable, Sendable {
        let tone: String
        let lead: String
        let notes: [String]
    }
    struct Category: Decodable, Sendable, Identifiable {
        let categoryId: String?
        let name: String
        let icon: String?
        let color: String?
        let totalMinor: Int
        var id: String { categoryId ?? "none" }
    }
    struct Member: Decodable, Sendable, Identifiable {
        let memberId: String
        let name: String
        let totalMinor: Int
        var id: String { memberId }
    }
    struct Workspace: Decodable, Sendable {
        let name: String
        let currency: String
    }
    let label: String
    let isPartial: Bool
    let figures: Figures
    let summary: Summary
    let narration: Narration
    let categories: [Category]
    let members: [Member]
    let transactions: [PurchaseItem]
    let rangeFrom: String
    let rangeTo: String
    let asOf: String
    let hasPrev: Bool
    let hasNext: Bool
    let prevMonth: String
    let nextMonth: String
    let workspace: Workspace
    let generatedAt: String
}
