import SwiftUI

/// A month of what's still to come: bills going out, income coming in,
/// buckets filling. The grid shows the month's shape, the list below says
/// what's in it. Swipe the grid sideways to step months, as on the web.
struct CalendarScreen: View {
    let me: Me

    @Environment(Session.self) private var session
    @Environment(\.ledgerAccent) private var accent
    @State private var month: String?
    @State private var data: CalendarMonth?
    @State private var errorText: String?
    @State private var openDay: CalendarMonth.Day?
    @State private var dragX: CGFloat = 0

    private static let weekdays = ["M", "T", "W", "T", "F", "S", "S"]
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 7)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header
                if let d = data {
                    hero(d).padding(.top, 16)
                    grid(d).padding(.top, 20)
                    agenda(d).padding(.top, 24)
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
        .navigationTitle("Scheduled")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: month) { await load() }
        .onChange(of: Connectivity.shared.reconnects) { Task { await load() } }
        .refreshable { await load() }
        .sheet(item: $openDay) { day in
            if let d = data { DaySheet(day: day, data: d) }
        }
    }

    private var header: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 2) {
                Text(data?.month.label ?? " ")
                    .font(Typeface.display(30))
                    .foregroundStyle(Palette.ink)
                    .contentTransition(.opacity)
            }
            Spacer()
            HStack(spacing: 8) {
                Button { step(-1) } label: { Image(systemName: "chevron.left").frame(width: 30, height: 30) }
                    .accessibilityLabel("Previous month")
                Button { step(1) } label: { Image(systemName: "chevron.right").frame(width: 30, height: 30) }
                    .accessibilityLabel("Next month")
            }
            .buttonStyle(.glass)
            .foregroundStyle(Palette.ink2)
        }
        .padding(.top, 4)
    }

    private func step(_ dir: Int) {
        guard let m = data?.month else { return }
        Haptics.selection()
        month = dir < 0 ? m.prev : m.next
    }

    private func monthName(_ d: CalendarMonth) -> String {
        d.month.label.components(separatedBy: " ").first ?? d.month.label
    }

    private func hero(_ d: CalendarMonth) -> some View {
        HeroCard(overline: "\(monthName(d)) · still to go out", glow: accent) {
            HeroFigure(minor: d.month.outMinor, currency: d.currency)
            if d.month.inMinor > 0 {
                Text("+\(Format.money(d.month.inMinor, d.currency))")
                    .foregroundStyle(Palette.approve)
                    .font(Typeface.body(15))
                + Text(" coming in")
                    .foregroundStyle(Palette.ink2)
                    .font(Typeface.body(15))
            }
        }
        .monospacedDigit()
    }

    // MARK: grid

    private func grid(_ d: CalendarMonth) -> some View {
        LazyVGrid(columns: columns, spacing: 6) {
            // Every cell in one grid needs its own identity: plain Ints here
            // collided with the day numbers and hid the first week.
            ForEach(Self.weekdays.indices.map { "w\($0)" }, id: \.self) { key in
                Text(Self.weekdays[Int(key.dropFirst())!])
                    .font(Typeface.body(12, .semibold))
                    .foregroundStyle(Palette.ink3)
                    .frame(maxWidth: .infinity)
                    .padding(.bottom, 4)
            }
            ForEach((0..<d.month.leadingBlanks).map { "b\($0)" }, id: \.self) { _ in
                Color.clear.frame(height: 54)
            }
            ForEach(d.days, id: \.gridKey) { day in dayCell(day, d) }
        }
        .offset(x: dragX)
        .simultaneousGesture(
            DragGesture(minimumDistance: 24)
                .onChanged { v in
                    if abs(v.translation.width) > abs(v.translation.height) { dragX = v.translation.width / 3 }
                }
                .onEnded { v in
                    withAnimation(.snappy(duration: 0.24)) { dragX = 0 }
                    guard abs(v.translation.width) > 60, abs(v.translation.width) > abs(v.translation.height) * 1.5 else { return }
                    step(v.translation.width > 0 ? -1 : 1)
                }
        )
    }

    private func isPast(_ day: Int, _ d: CalendarMonth) -> Bool {
        d.todayDay.map { day < $0 } ?? false
    }

    private func dayCell(_ day: CalendarMonth.Day, _ d: CalendarMonth) -> some View {
        let isToday = d.todayDay == day.day
        let has = !day.entries.isEmpty
        let past = isPast(day.day, d)
        return Button {
            guard has else { return }
            Haptics.tap()
            openDay = day
        } label: {
            VStack(spacing: 2) {
                Text("\(day.day)")
                    .font(Typeface.body(15, isToday ? .bold : .regular))
                    .foregroundStyle(isToday ? accent : has ? Palette.ink : Palette.ink3)
                if day.inMinor > 0 {
                    Text("+" + Format.whole(day.inMinor, d.currency))
                        .font(Typeface.body(11, .semibold))
                        .foregroundStyle(Palette.approve)
                } else if day.outMinor > 0 {
                    Text(Format.whole(day.outMinor, d.currency))
                        .font(Typeface.body(11, .semibold))
                        .foregroundStyle(Palette.ink)
                }
            }
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity, minHeight: 54)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(has ? Palette.surface2 : .clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(isToday ? accent : .clear, lineWidth: 1.5)
            )
            .opacity(past ? 0.45 : 1)
        }
        .buttonStyle(.plain)
        .disabled(!has)
        .accessibilityLabel(dayLabel(day, d))
    }

    private func dayLabel(_ day: CalendarMonth.Day, _ d: CalendarMonth) -> String {
        var parts = ["\(monthName(d)) \(day.day)"]
        if day.inMinor > 0 { parts.append("\(Format.money(day.inMinor, d.currency)) in") }
        if day.outMinor > 0 { parts.append("\(Format.money(day.outMinor, d.currency)) out") }
        return parts.joined(separator: ", ")
    }

    // MARK: agenda

    @ViewBuilder
    private func agenda(_ d: CalendarMonth) -> some View {
        let days = d.days.filter { !$0.entries.isEmpty && !isPast($0.day, d) }
        if days.isEmpty {
            Text(d.isThisMonth ? "Nothing else scheduled this month." : "Nothing scheduled in \(monthName(d)).")
                .font(Typeface.body(15))
                .foregroundStyle(Palette.ink3)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: d.isThisMonth ? "Coming up" : "In \(monthName(d))")
                CardStack {
                    ForEach(days) { day in
                        Button { openDay = day } label: { agendaRow(day, d) }
                            .buttonStyle(RowPressStyle())
                    }
                }
                if days.contains(where: { $0.entries.contains(where: \.estimate) }) {
                    Text("Dotted figures are estimates: what those bills cost last time.")
                        .font(Typeface.body(12))
                        .foregroundStyle(Palette.ink3)
                        .padding(.horizontal, 4)
                }
            }
        }
    }

    private func agendaRow(_ day: CalendarMonth.Day, _ d: CalendarMonth) -> some View {
        let isToday = d.todayDay == day.day
        return HStack(alignment: .top, spacing: 14) {
            VStack(spacing: 0) {
                Text(isToday ? "TODAY" : weekday(day.day, d).uppercased())
                    .font(Typeface.body(11, .semibold))
                    .foregroundStyle(isToday ? accent : Palette.ink3)
                Text("\(day.day)")
                    .font(Typeface.display(22))
                    .foregroundStyle(isToday ? accent : Palette.ink)
            }
            .frame(width: 44)
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(day.entries.enumerated()), id: \.offset) { _, e in
                    EntryLine(entry: e, currency: d.currency)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
    }

    private func weekday(_ n: Int, _ d: CalendarMonth) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let date = cal.date(from: DateComponents(year: d.month.y, month: d.month.m, day: n)) ?? .now
        return date.formatted(Date.FormatStyle(timeZone: cal.timeZone).weekday(.abbreviated))
    }

    private func load() async {
        guard let api = session.api else { return }
        do {
            let next: CalendarMonth = try await api.get("calendar", query: month.map { [.init(name: "m", value: $0)] } ?? [])
            withAnimation(.easeOut(duration: 0.2)) { data = next }
            errorText = nil
        } catch is CancellationError {
        } catch {
            session.handle(error)
            errorText = error.localizedDescription
        }
    }
}

/// One scheduled thing: what, what kind, how much. Estimates are underlined dotted.
struct EntryLine: View {
    let entry: CalendarMonth.Entry
    let currency: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.label)
                    .font(Typeface.body(15))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                Text(kindLabel)
                    .font(Typeface.body(12))
                    .foregroundStyle(kindColor)
            }
            Spacer(minLength: 8)
            Text((entry.direction == "in" ? "+" : "") + Format.money(entry.amountMinor, currency))
                .font(Typeface.body(15, entry.direction == "none" ? .regular : .semibold))
                .monospacedDigit()
                .foregroundStyle(entry.direction == "in" ? Palette.approve : entry.direction == "none" ? Palette.ink3 : Palette.ink)
                .underline(entry.estimate, pattern: .dot, color: Palette.ink3)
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

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(Array(day.entries.enumerated()), id: \.offset) { i, e in
                        if i > 0 { Rule() }
                        EntryLine(entry: e, currency: data.currency)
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
}
