import Observation
import SwiftUI

/// Where the Harmony sheet sends you, and who's listening: the tab view.
@Observable
final class AppRoutes {
    static let shared = AppRoutes()
    var harmonyOpen = false
    /// A tab Harmony asked to open (0 Ledger, 1 Activity, 2 Plan, 3 Income).
    var tab: Int?
    /// A sentence for the new purchase sheet to read in.
    var describe: String?
}

/// Harmony's face: the button that opens it, for any screen's toolbar.
struct HarmonyButton: View {
    var body: some View {
        Button { AppRoutes.shared.harmonyOpen = true } label: { HarmonyFace(size: 38) }
            .buttonStyle(.plain)
            .accessibilityLabel("Ask Harmony")
    }
}

/// Ask about the household's money in plain words. The web assistant's own
/// answers (the server's deterministic parser first, the optional model only
/// to narrate its figures), and its proposals, which you confirm here.
struct HarmonySheet: View {
    let me: Me

    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @Environment(\.ledgerAccent) private var accent
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var query = ""
    @State private var turns: [Turn] = []
    @State private var asking = false
    @State private var mood = HarmonyBird.Mood.idle
    @FocusState private var focused: Bool

    struct Turn: Identifiable {
        let id = UUID()
        let question: String
        var reply: HarmonyReply?
        var failed: String?
        var done: String?
        var acting = false
    }

    private static let suggestions = [
        "How much is safe to spend?",
        "What did we spend this month?",
        "Net position this month",
        "Spending on groceries this week"
    ]

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        if turns.isEmpty { intro }
                        ForEach($turns) { $turn in
                            turnView($turn).id(turn.id)
                        }
                    }
                    .padding(20)
                }
                .scrollDismissesKeyboard(.interactively)
                // To the question, then to its answer, then to what confirming did.
                .onChange(of: [turns.count, turns.count { $0.reply != nil || $0.failed != nil }, turns.count { $0.done != nil }]) {
                    if let last = turns.last { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    // Once you're talking, Harmony stands on the edge of the ask bar.
                    if !turns.isEmpty, !typeSize.isAccessibilitySize, !focused {
                        HarmonyBird(mood: mood)
                            .frame(width: 92, height: 92)
                            .padding(.leading, 12)
                            .padding(.bottom, -14)
                            .zIndex(1)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                    askBar
                }
                .animation(.snappy(duration: 0.3), value: turns.isEmpty)
                .animation(.easeOut(duration: 0.2), value: focused)
            }
            .paperBackground()
            .navigationTitle("Harmony")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }

    private var intro: some View {
        let big = typeSize.isAccessibilitySize
        return VStack(alignment: .leading, spacing: 14) {
            HarmonyBird(mood: mood)
                .frame(width: big ? 150 : 210, height: big ? 150 : 210)
                .frame(maxWidth: .infinity)
                .padding(.top, -24)
                .padding(.bottom, -14)
            Text("Ask about your money")
                .font(Typeface.display(24, relativeTo: .title2))
                .foregroundStyle(Palette.ink)
                .accessibilityAddTraits(.isHeader)
            Text("Spending by month, week or category, what's safe to spend, your net position. It can set up a bucket, add income or set a budget too, and you confirm before anything changes.")
                .font(Typeface.body(15))
                .foregroundStyle(Palette.ink2)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14, alignment: .top), count: big ? 1 : 2), spacing: 14) {
                ForEach(Array(Self.suggestions.enumerated()), id: \.offset) { i, s in
                    Button { Task { await ask(s) } } label: {
                        Text(s)
                            .font(Typeface.body(15, .medium))
                            .foregroundStyle(Palette.ink)
                            .multilineTextAlignment(.leading)
                            .padding(.horizontal, 14)
                            .padding(.top, 20)
                            .padding(.bottom, 14)
                            .frame(maxWidth: .infinity, minHeight: 84, maxHeight: .infinity, alignment: .topLeading)
                            .background(Note())
                    }
                    .buttonStyle(RowPressStyle())
                    .rotationEffect(.degrees([-1.6, 1.2, 0.9, -1.1][i % 4]))
                }
            }
            .padding(.top, 8)
        }
    }

    @ViewBuilder
    private func turnView(_ turn: Binding<Turn>) -> some View {
        let t = turn.wrappedValue
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Spacer(minLength: 48)
                Text(t.question)
                    .font(Typeface.body(16))
                    .foregroundStyle(Palette.paper)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Palette.ink))
                    .rotationEffect(.degrees(0.8))
            }
            if let r = t.reply {
                replyCard(r, turn: turn)
            } else if let f = t.failed {
                Text(f).font(Typeface.body(15)).foregroundStyle(Palette.deny)
            } else {
                Text("Looking through the ledger…")
                    .font(Typeface.body(15))
                    .foregroundStyle(Palette.ink3)
                    .padding(.leading, 4)
            }
        }
    }

    /// The answer on a torn-off slip. A change she proposes waits under the
    /// perforation until you confirm it.
    private func replyCard(_ r: HarmonyReply, turn: Binding<Turn>) -> some View {
        let t = turn.wrappedValue
        let proposes = t.done == nil && r.propose != nil && r.propose?.intent != "navigate"
        return VStack(alignment: .leading, spacing: 12) {
            Text(r.answer)
                .font(Typeface.body(17))
                .foregroundStyle(Palette.ink)
                .textSelection(.enabled)
            if let detail = r.detail, !detail.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(detail.enumerated()), id: \.offset) { i, d in
                        SlipRule()
                        ViewThatFits(in: .horizontal) {
                            HStack {
                                Text(d.label).font(Typeface.body(15)).foregroundStyle(Palette.ink2).lineLimit(1)
                                Spacer()
                                figure(d.amountMinor)
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(d.label).font(Typeface.body(15)).foregroundStyle(Palette.ink2)
                                figure(d.amountMinor)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.vertical, 9)
                    }
                }
            }
            if proposes {
                SlipRule()
                Text("Nothing changes until you confirm.")
                    .font(Typeface.body(13))
                    .foregroundStyle(Palette.ink3)
            }
            if let done = t.done {
                SlipRule()
                HStack(spacing: 12) {
                    Text("DONE")
                        .font(.custom("AtkinsonHyperlegible-Bold", fixedSize: 18))
                        .tracking(2)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Palette.approve, lineWidth: 3))
                        .rotationEffect(.degrees(-7))
                        .accessibilityHidden(true)
                    Text(done).font(Typeface.body(15))
                }
                .foregroundStyle(Palette.approve)
                .transition(.opacity)
            } else if let p = r.propose {
                proposalActions(p, turn: turn)
            } else if let describe = r.describe {
                Button {
                    AppRoutes.shared.describe = describe
                    AppRoutes.shared.tab = 0
                    dismiss()
                } label: { Label("Open the new purchase form", systemImage: "plus") }
                    .buttonStyle(OutlineButtonStyle(tint: accent))
                    .font(Typeface.body(15, .semibold))
            }
        }
        .padding(18)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SlipShape().fill(Palette.surface).shadow(color: .black.opacity(0.13), radius: 10, y: 5))
    }

    private func figure(_ minor: String) -> some View {
        Text(Format.money(Int(minor) ?? 0, me.workspace.currency))
            .font(Typeface.body(16, .semibold))
            .monospacedDigit()
            .foregroundStyle(Palette.ink)
    }

    @ViewBuilder
    private func proposalActions(_ p: HarmonyProposal, turn: Binding<Turn>) -> some View {
        if p.intent == "navigate", let target = p.target {
            Button {
                open(target)
            } label: { Label("Open \(target.capitalized)", systemImage: "arrow.right") }
                .buttonStyle(OutlineButtonStyle(tint: accent))
                .font(Typeface.body(15, .semibold))
        } else {
            Button {
                Task { await execute(p, turn: turn) }
            } label: {
                HStack(spacing: 8) {
                    if turn.wrappedValue.acting { ProgressView().tint(Palette.paper) }
                    Text(confirmLabel(p))
                }
            }
            .buttonStyle(InkButtonStyle())
            .disabled(turn.wrappedValue.acting)
        }
    }

    private func confirmLabel(_ p: HarmonyProposal) -> String {
        switch p.intent {
        case "create_bucket": "Create the bucket"
        case "create_income": "Add the income"
        case "set_budget": "Set the budget"
        default: "Do it"
        }
    }

    private var askBar: some View {
        HStack(spacing: 10) {
            TextField("Ask Harmony…", text: $query, axis: .vertical)
                .font(Typeface.body(17))
                .lineLimit(1...4)
                .focused($focused)
                .submitLabel(.send)
                .onSubmit { Task { await ask(query) } }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(Capsule().fill(Palette.surface))
                .overlay(Capsule().strokeBorder(Palette.hairlineStrong))
            Button { Task { await ask(query) } } label: {
                Image(systemName: "arrow.up").font(.system(size: 17, weight: .semibold)).frame(width: 30, height: 30)
            }
            .buttonStyle(.glassProminent)
            .disabled(query.trimmingCharacters(in: .whitespaces).isEmpty || asking)
            .accessibilityLabel("Ask")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Palette.paper.opacity(0.94))
    }

    private func open(_ target: String) {
        switch target {
        case "purchases": AppRoutes.shared.tab = 0
        case "analytics": AppRoutes.shared.tab = 1
        case "buckets", "recurring": AppRoutes.shared.tab = 2
        case "income": AppRoutes.shared.tab = 3
        default: AppRoutes.shared.tab = 0
        }
        dismiss()
    }

    private func ask(_ text: String) async {
        let q = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, !asking, let api = session.api else { return }
        query = ""
        // The keyboard goes, so she's seen thinking and the answer has room.
        focused = false
        asking = true
        defer { asking = false }
        mood = .thinking
        turns.append(Turn(question: q))
        let i = turns.count - 1
        do {
            let r: HarmonyReply = try await api.post("harmony", body: ["query": q])
            turns[i].reply = r
            mood = .found
            Haptics.tap()
        } catch {
            session.handle(error)
            turns[i].failed = error.localizedDescription
            mood = .idle
        }
    }

    private func execute(_ p: HarmonyProposal, turn: Binding<Turn>) async {
        guard let api = session.api else { return }
        focused = false
        turn.wrappedValue.acting = true
        defer { turn.wrappedValue.acting = false }
        do {
            let r: HarmonyReply = try await api.post("harmony/execute", json: ["proposal": p])
            turn.wrappedValue.done = r.answer
            mood = .found
            Haptics.success()
            Push.shared.dataChanged()
        } catch {
            session.handle(error)
            turn.wrappedValue.failed = error.localizedDescription
        }
    }
}

/// A small square-cut note held down by a strip of tape.
private struct Note: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 2)
            .fill(Palette.surface)
            .shadow(color: .black.opacity(0.14), radius: 6, y: 4)
            .overlay(alignment: .top) {
                Rectangle()
                    .fill(Palette.pending.opacity(0.22))
                    .frame(width: 44, height: 13)
                    .offset(y: -5)
            }
    }
}

nonisolated struct HarmonyReply: Decodable, Sendable {
    struct Detail: Decodable, Sendable {
        let label: String
        let amountMinor: String
    }
    let intent: String
    let answer: String
    let detail: [Detail]?
    let describe: String?
    let propose: HarmonyProposal?
}

/// A proposal, kept whole so it goes back to the server exactly as it came.
nonisolated struct HarmonyProposal: Codable, Sendable {
    let intent: String
    let target: String?
    private let raw: [String: JSONValue]

    init(from decoder: Decoder) throws {
        raw = try [String: JSONValue](from: decoder)
        intent = raw["intent"]?.string ?? ""
        target = raw["target"]?.string
    }

    func encode(to encoder: Encoder) throws { try raw.encode(to: encoder) }
}

nonisolated enum JSONValue: Codable, Sendable {
    case string(String), number(Double), bool(Bool), null

    var string: String? { if case .string(let s) = self { s } else { nil } }

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let n = try? c.decode(Double.self) { self = .number(n) }
        else { self = .string(try c.decode(String.self)) }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .string(let s): try c.encode(s)
        case .number(let n):
            if n.rounded() == n, abs(n) < 1e15 { try c.encode(Int(n)) } else { try c.encode(n) }
        case .bool(let b): try c.encode(b)
        case .null: try c.encodeNil()
        }
    }
}
