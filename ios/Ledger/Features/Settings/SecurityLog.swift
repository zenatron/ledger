import SwiftUI

/// The security log, kept as a bound logbook: days as headings, the time in
/// the margin, and anything that doesn't add up stamped in red.
struct SecurityLogScreen: View {
    @Environment(Session.self) private var session
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var events: [SecurityEvent]?
    @State private var errorText: String?

    private static let spine: CGFloat = 20

    var body: some View {
        ScrollView {
            if let events {
                if events.isEmpty {
                    Text("Nothing logged yet.").font(Typeface.body(15)).foregroundStyle(Palette.ink3).padding(.top, 40)
                } else {
                    book(events).padding(.horizontal, 14).padding(.vertical, 16)
                }
            } else if let errorText {
                Text(errorText).font(Typeface.body(16)).foregroundStyle(Palette.ink3).padding(20)
            } else {
                ProgressView().frame(maxWidth: .infinity).padding(.top, 60)
            }
        }
        .paperBackground()
        .navigationTitle("Security log")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .pullToRefresh { _ in await load() }
    }

    /// The page, stitched into its leather down the left.
    private func book(_ events: [SecurityEvent]) -> some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(days(events), id: \.day) { day, list in
                Text(day)
                    .font(Typeface.display(20, relativeTo: .title3))
                    .foregroundStyle(Palette.ink)
                    .padding(.horizontal, 12)
                    .padding(.top, 20)
                    .padding(.bottom, 8)
                    .accessibilityAddTraits(.isHeader)
                Rule(strong: true)
                ForEach(list) { e in
                    row(e)
                    Rectangle().fill(Palette.info.opacity(0.22)).frame(height: 1)
                }
            }
        }
        .padding(.bottom, 24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surface)
        .padding(.leading, Self.spine)
        .background(alignment: .leading) { leather }
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .shadow(color: .black.opacity(0.16), radius: 9, y: 5)
    }

    private var leather: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.30, green: 0.09, blue: 0.08), Color(red: 0.52, green: 0.19, blue: 0.16),
                                    Color(red: 0.36, green: 0.11, blue: 0.10)], startPoint: .leading, endPoint: .trailing)
            GeometryReader { g in
                Path { $0.move(to: CGPoint(x: g.size.width / 2, y: 8)); $0.addLine(to: CGPoint(x: g.size.width / 2, y: g.size.height - 8)) }
                    .stroke(Color(red: 0.93, green: 0.78, blue: 0.5).opacity(0.75), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [7, 6]))
            }
        }
        .frame(width: Self.spine)
        .accessibilityHidden(true)
    }

    /// Newest first, as they come, under the day each happened.
    private func days(_ events: [SecurityEvent]) -> [(day: String, events: [SecurityEvent])] {
        let cal = Calendar.current
        var out: [(day: String, events: [SecurityEvent])] = []
        for e in events {
            let name = cal.isDateInToday(e.at) ? "Today" : cal.isDateInYesterday(e.at) ? "Yesterday"
                : e.at.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().year())
            if out.last?.day == name { out[out.count - 1].events.append(e) } else { out.append((name, [e])) }
        }
        return out
    }

    private func row(_ e: SecurityEvent) -> some View {
        let big = textSize.isAccessibilitySize
        let layout = big ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 18))
        return layout {
            Text(e.at.formatted(date: .omitted, time: .shortened))
                .font(Typeface.body(13, .medium))
                .monospacedDigit()
                .foregroundStyle(e.mismatch ? Palette.deny : Palette.ink3)
                .frame(width: big ? nil : 58, alignment: .trailing)
            VStack(alignment: .leading, spacing: 3) {
                Text(e.text).font(Typeface.body(16, e.mismatch ? .semibold : .regular)).foregroundStyle(Palette.ink)
                if e.device != nil || e.ip != nil {
                    Text([e.device, e.ip].compactMap { $0 }.joined(separator: " · "))
                        .font(Typeface.body(13))
                        .monospacedDigit()
                        .foregroundStyle(e.mismatch ? Palette.deny : Palette.ink3)
                }
                if e.mismatch { RubberStamp(text: "Check this device").padding(.top, 4) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 11)
        .background(alignment: .leading) {
            // The margin rule.
            if !big { Rectangle().fill(Palette.deny.opacity(0.3)).frame(width: 1).padding(.leading, 77).padding(.vertical, -1) }
        }
        .background(e.mismatch ? Palette.deny.opacity(0.1) : .clear)
        .accessibilityElement(children: .combine)
    }

    private func load() async {
        guard let api = session.api else { return }
        do {
            let p: SecurityLogPage = try await api.get("security")
            events = p.events
        } catch {
            session.handle(error)
            errorText = error.localizedDescription
        }
    }
}

nonisolated struct SecurityLogPage: Decodable, Sendable {
    let events: [SecurityEvent]
}

nonisolated struct SecurityEvent: Decodable, Sendable, Identifiable {
    let id: String
    let at: Date
    let text: String
    let device: String?
    let mismatch: Bool
    let ip: String?
}
