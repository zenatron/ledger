import SwiftUI

/// Settings → Help: the app's rules, the same sections the web shows
/// ($lib/help.ts), each folded until opened.
struct HelpScreen: View {
    @Environment(Session.self) private var session
    @Environment(\.ledgerAccent) private var accent
    @State private var groups: [HelpPage.Group]?
    @State private var loadError: Error?
    @State private var open: Set<String> = []
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        ScrollView {
            LoadGate(value: groups, error: loadError) { gs in
                VStack(alignment: .leading, spacing: 24) {
                    ForEach(gs, id: \.label) { g in
                        VStack(alignment: .leading, spacing: 10) {
                            Overline(text: g.label).padding(.horizontal, 4)
                            CardStack(inset: 58) {
                                ForEach(g.sections, id: \.id) { s in
                                    section(s, number: number(s.id, in: gs))
                                }
                            }
                        }
                    }
                }
            }
            .padding(20)
        }
        .paperBackground()
        .navigationTitle("Help")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .sensoryFeedback(.selection, trigger: open)
    }

    /// Its place in the book, counted straight through.
    private func number(_ id: String, in groups: [HelpPage.Group]) -> Int {
        (groups.flatMap(\.sections).firstIndex { $0.id == id } ?? 0) + 1
    }

    private func section(_ s: HelpPage.Section, number: Int) -> some View {
        let isOpen = open.contains(s.id)
        return VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(still ? nil : .snappy(duration: 0.24)) {
                    if isOpen { open.remove(s.id) } else { open.insert(s.id) }
                }
            } label: {
                HStack(spacing: 14) {
                    Text("\(number)")
                        .font(Typeface.display(17))
                        .monospacedDigit()
                        .foregroundStyle(isOpen ? accent : Palette.ink4)
                        .frame(minWidth: 28)
                        .accessibilityHidden(true)
                    Text(s.title).font(Typeface.body(17, isOpen ? .semibold : .regular)).foregroundStyle(Palette.ink)
                        .multilineTextAlignment(.leading)
                    Spacer()
                    Image(systemName: "chevron.down")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Palette.ink4)
                        .rotationEffect(.degrees(isOpen ? 180 : 0))
                }
                .frame(minHeight: 32)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if isOpen {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(s.body.enumerated()), id: \.offset) { _, p in
                        Text((try? AttributedString(markdown: p)) ?? AttributedString(p))
                            .font(Typeface.body(15))
                            .foregroundStyle(Palette.ink2)
                    }
                }
                .padding(.leading, 42)
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        // A ribbon marks the page you're on.
        .overlay(alignment: .topTrailing) {
            if isOpen {
                Bookmark().fill(Palette.deny).frame(width: 14, height: 30).padding(.trailing, 46).accessibilityHidden(true)
            }
        }
    }

    private func load() async {
        guard let api = session.api else { return }
        do {
            let p: HelpPage = try await api.get("help")
            groups = p.groups
        } catch {
            session.handle(error)
            loadError = error
        }
    }
}

private nonisolated struct Bookmark: Shape {
    func path(in r: CGRect) -> Path {
        Path { p in
            p.addLines([CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY),
                        CGPoint(x: r.midX, y: r.maxY - 7), CGPoint(x: r.minX, y: r.maxY)])
            p.closeSubpath()
        }
    }
}

nonisolated struct HelpPage: Decodable, Sendable {
    struct Section: Decodable, Sendable {
        let id: String
        let title: String
        let body: [String]
    }
    struct Group: Decodable, Sendable {
        let label: String
        let sections: [Section]
    }
    let groups: [Group]
}
