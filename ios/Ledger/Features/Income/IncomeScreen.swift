import SwiftUI

/// What comes in: the month's income as stacks of coins, one a source; how
/// much of it is already spoken for; then the one-offs.
struct IncomeScreen: View {
    let me: Me

    @Environment(Session.self) private var session
    @State private var page: IncomePage?
    @State private var errorText: String?
    /// What the Plan tab holds, for how much of the income is spoken for. The page stands without it.
    @State private var plan: PlanPage?
    @State private var composing = false
    @State private var editing: IncomeEntry?
    @State private var removing: IncomeEntry?
    @State private var changed = 0

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 44) {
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
            .scrollEdgeEffectStyle(.soft, for: .top)
            .paperBackground()
            .navigationTitle("Income")
            .navigationSubtitle(me.workspace.name)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { HarmonyButton() }
            }
            .pullToRefresh { _ in await load() }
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
        let monthly = p.entries.filter(\.recurring)
        let total = monthly.reduce(0) { $0 + $1.amountMinor }

        if p.entries.isEmpty {
            EmptyCard(art: "stacks", title: "No income yet",
                      text: "Add a salary or a one-off and Safe to Spend starts counting it.",
                      action: ("Add Income", { composing = true }))
        }
        if !monthly.isEmpty {
            VStack(spacing: 0) {
                VStack(spacing: 4) {
                    SplitFigure(minor: total, currency: p.currency)
                    Text("Coming in each month")
                        .font(Typeface.body(17, .medium))
                    Text("\(Format.money(total * 12, p.currency)) a year")
                        .font(Typeface.body(15))
                        .monospacedDigit()
                }
                .foregroundStyle(Palette.ink3)
                .accessibilityElement(children: .combine)
                IncomeStacks(entries: monthly, currency: p.currency, onEdit: { editing = $0 }, onRemove: { removing = $0 })
                    .padding(.top, 20)
            }
            .frame(maxWidth: .infinity)
        }
        if !p.entries.isEmpty {
            Button { composing = true } label: {
                Label("Add Income", systemImage: "plus").font(Typeface.body(16, .semibold)).padding(.horizontal, 6)
            }
            .buttonStyle(.glass)
            .controlSize(.large)
            .frame(maxWidth: .infinity)
            .padding(.top, monthly.isEmpty ? 0 : -20)
        }
        if let plan {
            IncomeUses(monthlyMinor: total, currency: p.currency, plan: plan) { AppRoutes.shared.tab = 2 }
        }
        IncomeOneOffs(page: p, onEdit: { editing = $0 }, onRemove: { removing = $0 })
    }

    // MARK: data

    private func load() async {
        guard let api = session.api else { return }
        do {
            async let planned: PlanPage? = try? api.get("plan")
            let next: IncomePage = try await api.get("income")
            withAnimation(.easeOut(duration: 0.2)) { page = next }
            if let planned = await planned { withAnimation(.easeOut(duration: 0.2)) { plan = planned } }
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
