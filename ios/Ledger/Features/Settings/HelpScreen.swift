import SwiftUI

/// Settings → Help: the app's rules, the same sections the web shows
/// ($lib/help.ts), each folded until opened.
struct HelpScreen: View {
    @Environment(Session.self) private var session
    @Environment(\.ledgerAccent) private var accent
    @State private var groups: [HelpPage.Group]?
    @State private var loadError: Error?
    @State private var open: Set<String> = []

    var body: some View {
        ScrollView {
            LoadGate(value: groups, error: loadError) { gs in
                VStack(alignment: .leading, spacing: 24) {
                    ForEach(gs, id: \.label) { g in
                        VStack(alignment: .leading, spacing: 10) {
                            Overline(text: g.label).padding(.horizontal, 4)
                            CardStack(inset: 72) {
                                ForEach(g.sections, id: \.id) { s in section(s) }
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

    private func section(_ s: HelpPage.Section) -> some View {
        let isOpen = open.contains(s.id)
        return VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(.snappy(duration: 0.24)) {
                    if isOpen { open.remove(s.id) } else { open.insert(s.id) }
                }
            } label: {
                HStack(spacing: 14) {
                    Image(systemName: Self.symbol(s.icon))
                        .font(.system(size: 16))
                        .foregroundStyle(accent)
                        .frame(width: 36, height: 36)
                        .background(Circle().fill(accent.opacity(0.14)))
                    Text(s.title).font(Typeface.body(17)).foregroundStyle(Palette.ink)
                    Spacer()
                    Image(systemName: "chevron.down")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Palette.ink4)
                        .rotationEffect(.degrees(isOpen ? 180 : 0))
                }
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
                .padding(.leading, 50)
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    static func symbol(_ icon: String) -> String {
        switch icon {
        case "card": "creditcard"
        case "checkmark": "checkmark"
        case "bell": "bell"
        case "gift": "gift"
        case "moon": "moon"
        case "chart": "chart.bar"
        case "repeat": "repeat"
        case "bank": "building.columns"
        case "dollar": "dollarsign.circle"
        case "people": "person.2"
        case "sparkle": "sparkles"
        case "wallet": "wallet.bifold"
        case "notepad": "note.text"
        case "message": "message"
        case "piggy": "banknote"
        default: "questionmark.circle"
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

nonisolated struct HelpPage: Decodable, Sendable {
    struct Section: Decodable, Sendable {
        let id: String
        let icon: String
        let title: String
        let body: [String]
    }
    struct Group: Decodable, Sendable {
        let label: String
        let sections: [Section]
    }
    let groups: [Group]
}
