import Charts
import SwiftUI

/// The window's spending as a running total, the way a ledger carries a
/// balance forward: an ink line for this one over a faint carbon copy of the
/// last, under the budget's ruled line. Each step is a day's purchases.
struct SpendingLine: View {
    let track: SpendingTrack
    /// The slot under the finger, from 1; nil once it lifts.
    @Binding var slot: Int?

    @Environment(\.ledgerAccent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drawn = false

    private struct Point: Identifiable {
        let id: Int
        let minor: Int
    }

    private var raw: Binding<Double?> {
        Binding(get: { slot.map(Double.init) },
                set: { x in slot = x.map { min(max(Int($0.rounded()), 1), track.reached) } })
    }

    private func points(_ running: [Int], through end: Int? = nil) -> [Point] {
        let shown = running.prefix(end ?? running.count)
        return [Point(id: 0, minor: 0)] + shown.enumerated().map { Point(id: $0.offset + 1, minor: $0.element) }
    }

    var body: some View {
        let mark = slot ?? track.reached
        Chart {
            if track.hasPrevious {
                ForEach(points(track.previous)) { p in
                    LineMark(x: .value("Day", p.id), y: .value("Spent", p.minor), series: .value("Window", "before"))
                        .interpolationMethod(track.stepped ? .stepEnd : .linear)
                        .foregroundStyle(Palette.ink4.opacity(0.55))
                        .lineStyle(StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                }
            }
            if let cap = track.shownBudget {
                RuleMark(y: .value("Budget", cap))
                    .foregroundStyle(Palette.hairlineStrong)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 4]))
                    .annotation(position: .top, alignment: .leading, spacing: 3) {
                        Text("Budget")
                            .font(Typeface.body(11, .medium, relativeTo: .caption2))
                            .foregroundStyle(Palette.ink3)
                    }
            }
            // Ink soaks a little way into the paper around the stroke.
            ForEach(points(track.running, through: track.reached)) { p in
                LineMark(x: .value("Day", p.id), y: .value("Spent", p.minor), series: .value("Window", "bleed"))
                    .interpolationMethod(track.stepped ? .stepEnd : .linear)
                    .foregroundStyle(Palette.ink.opacity(0.12))
                    .lineStyle(StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))
            }
            ForEach(points(track.running, through: track.reached)) { p in
                AreaMark(x: .value("Day", p.id), y: .value("Spent", p.minor))
                    .interpolationMethod(track.stepped ? .stepEnd : .linear)
                    .foregroundStyle(Palette.ink.opacity(0.05))
                LineMark(x: .value("Day", p.id), y: .value("Spent", p.minor), series: .value("Window", "this"))
                    .interpolationMethod(track.stepped ? .stepEnd : .linear)
                    .foregroundStyle(Palette.ink)
                    .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
            }
            if slot != nil {
                if track.hasPrevious {
                    PointMark(x: .value("Day", mark), y: .value("Spent", track.previousTotal(at: mark)))
                        .symbolSize(36)
                        .foregroundStyle(Palette.ink4)
                }
            }
            if slot != nil || !track.complete {
                // Wet ink where the pen is.
                PointMark(x: .value("Day", mark), y: .value("Spent", track.total(at: mark)))
                    .symbolSize(130)
                    .foregroundStyle(Palette.ink)
                PointMark(x: .value("Day", mark), y: .value("Spent", track.total(at: mark)))
                    .symbolSize(30)
                    .foregroundStyle(accent)
            }
        }
        .chartXScale(domain: 0...track.end)
        .chartYScale(domain: track.floor...track.ceiling)
        .chartXSelection(value: raw)
        .chartLegend(.hidden)
        .chartYAxis(.hidden)
        .chartXAxis {
            AxisMarks(values: track.ticks.map(\.slot)) { v in
                if let n = v.as(Int.self), let tick = track.ticks.first(where: { $0.slot == n }) {
                    AxisValueLabel(anchor: tick.anchor) {
                        Text(tick.label)
                            .font(Typeface.body(12, .medium, relativeTo: .caption2))
                            .foregroundStyle(Palette.ink3)
                    }
                }
            }
        }
        // A slide rule's brass runner under the finger.
        .chartOverlay { proxy in
            GeometryReader { geo in
                if slot != nil, let frame = proxy.plotFrame, let x = proxy.position(forX: mark) {
                    let plot = geo[frame]
                    let width = plot.height * 0.25
                    ZStack {
                        Rectangle().fill(.white.opacity(0.14)).frame(width: width * 0.66)
                        Image("act-cursor").resizable()
                    }
                    .frame(width: width, height: plot.height)
                    .position(x: plot.minX + x, y: plot.midY)
                    .allowsHitTesting(false)
                }
            }
        }
        // The line is drawn once, left to right, when the page first opens.
        .mask(alignment: .leading) {
            Rectangle().scaleEffect(x: drawn || reduceMotion ? 1 : 0, anchor: .leading).padding(-12)
        }
        .onAppear { withAnimation(.easeOut(duration: 0.5)) { drawn = true } }
        .frame(height: 168)
        .padding(.leading, 18)
        .background(alignment: .top) { LedgerPaper().padding(.bottom, 20) }
        .accessibilityElement()
        .accessibilityLabel("Spending so far, day by day")
        .accessibilityValue(track.spoken)
        .accessibilityAdjustableAction { dir in
            let now = slot ?? track.reached
            slot = min(max(now + (dir == .increment ? 1 : -1), 1), track.reached)
        }
    }
}

/// The figures behind the line, worked out once from the server's bars.
struct SpendingTrack {
    struct Tick { let slot: Int; let label: String; let anchor: UnitPoint }

    let bars: [Activity.Bar]
    let running: [Int]
    let previous: [Int]
    let budget: Int?
    /// How far this window has got: today's slot, or all of it.
    let reached: Int
    let complete: Bool
    let stepped: Bool
    let currency: String

    init?(_ a: Activity) {
        guard a.bars.count > 1 else { return nil }
        bars = a.bars
        currency = a.currency
        var sum = 0
        running = a.bars.map { sum += $0.totalMinor; return sum }
        var before = 0
        previous = (a.fairComparison?.points ?? []).map { before += $0.totalMinor; return before }
        budget = a.budget.map(\.budgetMinor)
        let today = a.bars.firstIndex(where: \.today)
        complete = today == nil
        reached = (today ?? a.bars.count - 1) + 1
        stepped = a.meta.period != "year"
    }

    /// A week's last label is centred under its day, so it needs room to its right.
    var end: Double { Double(slots) + (slots <= 7 ? 0.3 : 0) }

    var slots: Int { max(bars.count, previous.count) }
    var hasPrevious: Bool { previous.contains { $0 != 0 } }

    func total(at slot: Int) -> Int { running[min(slot, running.count) - 1] }
    func previousTotal(at slot: Int) -> Int { previous.isEmpty ? 0 : previous[min(slot, previous.count) - 1] }

    private var highest: Int { max(running.prefix(reached).max() ?? 0, previous.max() ?? 0, 1) }

    /// A budget far above anything spent would flatten both lines to the floor.
    var shownBudget: Int? { budget.flatMap { $0 > 0 && $0 <= highest * 5 / 2 ? $0 : nil } }

    var ceiling: Double { Double(max(highest, shownBudget ?? 0)) * 1.12 }
    /// Below zero only when more came back than went out.
    var floor: Double { Double(min(0, running.prefix(reached).min() ?? 0, previous.min() ?? 0)) }

    /// Few enough labels that none collide: the ends and the weeks between.
    var ticks: [Tick] {
        let n = bars.count
        if n <= 7 { return bars.indices.map { Tick(slot: $0 + 1, label: bars[$0].label, anchor: .top) } }
        if n == 12 { return [0, 3, 6, 9].map { Tick(slot: $0 + 1, label: bars[$0].label, anchor: .top) } }
        return [1, 8, 15, 22, n].map { Tick(slot: $0, label: Self.dayNumber(bars[$0 - 1].key), anchor: $0 == n ? .topTrailing : .top) }
    }

    private static func dayNumber(_ key: String) -> String { String(Int(key.suffix(2)) ?? 0) }

    var spoken: String { "\(name(of: reached)), \(Format.money(total(at: reached), currency))" }

    /// "Tue, Dec 1", or a year's "Mar".
    func name(of slot: Int) -> String {
        let bar = bars[min(slot, bars.count) - 1]
        return Self.date(bar.key).map { $0.formatted(Self.style.weekday(.abbreviated).month(.abbreviated).day()) } ?? bar.label
    }

    private static let utc = TimeZone(identifier: "UTC")!
    private static let style = Date.FormatStyle(timeZone: utc)

    private static func date(_ key: String) -> Date? {
        guard key.count == 10 else { return nil }
        return try? Date(key, strategy: Date.ISO8601FormatStyle(timeZone: utc).year().month().day())
    }

    /// "November", from "2026-11-01".
    static func monthName(_ key: String) -> String? {
        date(key.count == 7 ? key + "-01" : key)?.formatted(style.month(.wide))
    }
}
