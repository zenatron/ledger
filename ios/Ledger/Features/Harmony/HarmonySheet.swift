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

/// Ask about the household's money in plain words, and follow up. The server
/// answers (from the ledger alone, or with the household's model when one is
/// connected); whatever would change something waits here to be confirmed.
struct HarmonySheet: View {
    let me: Me

    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @Environment(\.ledgerAccent) private var accent
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var query = ""
    @State private var turns: [Turn] = []
    /// The question still out, and the call carrying it.
    @State private var asking: (turn: Turn.ID, call: Task<Void, Never>)?
    @State private var mood = HarmonyBird.Mood.idle
    @State private var scroll: Scroll?
    @FocusState private var focused: Bool

    struct Turn: Identifiable {
        let id = UUID()
        let question: String
        var reply: HarmonyReply?
        var failed: String?
        /// The older single proposal: what confirming it said, or why it didn't.
        var done: String?
        var refused: String?
        var acting = false
        var actions: [ActionState] = []
    }

    private struct Scroll: Equatable {
        let turn: UUID
        let anchor: UnitPoint
        var tick = UUID()
    }

    /// Each of these is answered with or without a model.
    private static let suggestions = [
        "How much is safe to spend?",
        "What did we spend this month?",
        "Spending on groceries this week",
        "Log 12 on lunch"
    ]

    private var working: Bool {
        turns.contains { $0.acting || $0.actions.contains(.working) }
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        if turns.isEmpty { intro }
                        ForEach(turns) { turn in
                            turnView(turn).id(turn.id)
                        }
                    }
                    .padding(20)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: scroll) {
                    guard let scroll else { return }
                    withAnimation(still ? nil : .default) { proxy.scrollTo(scroll.turn, anchor: scroll.anchor) }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    // Once you're talking, Harmony stands on the edge of the ask bar.
                    // With slips to confirm she steps out, so she covers none of them.
                    if !turns.isEmpty, turns.last?.actions.isEmpty != false, !typeSize.isAccessibilitySize, !focused {
                        HarmonyBird(mood: mood)
                            .frame(width: 92, height: 92)
                            .padding(.leading, 12)
                            .padding(.bottom, -14)
                            .zIndex(1)
                            .allowsHitTesting(false)
                            .transition(still ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                    }
                    askBar
                }
                .animation(still ? nil : .snappy(duration: 0.3), value: turns.isEmpty)
                .animation(still ? nil : .easeOut(duration: 0.2), value: focused)
            }
            .paperBackground()
            .navigationTitle("Harmony")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !turns.isEmpty {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("New conversation", systemImage: "square.and.pencil", action: startOver)
                            .disabled(working)
                    }
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .onDisappear { asking?.call.cancel() }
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
            Text("Ask what you've spent, what's safe to spend or where you stand. Or have a purchase logged, income added, a bucket started or a budget set.")
                .font(Typeface.body(15))
                .foregroundStyle(Palette.ink2)
            Text("If your household has connected a model, you can ask about much more, follow up, and have other changes got ready. Nothing changes until you confirm.")
                .font(Typeface.body(15))
                .foregroundStyle(Palette.ink3)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14, alignment: .top), count: big ? 1 : 2), spacing: 14) {
                ForEach(Array(Self.suggestions.enumerated()), id: \.offset) { i, s in
                    Button { ask(s) } label: {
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

    private func turnView(_ t: Turn) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Spacer(minLength: typeSize.isAccessibilitySize ? 12 : 48)
                Text(t.question)
                    .font(Typeface.body(16))
                    .foregroundStyle(Palette.paper)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Palette.ink))
                    .rotationEffect(.degrees(0.8))
                    .accessibilityLabel("You asked: \(t.question)")
            }
            if let r = t.reply {
                replyCard(r, turn: t)
                ForEach(Array(r.actions.enumerated()), id: \.offset) { i, action in
                    ActionSlip(
                        action: action,
                        state: t.actions.indices.contains(i) ? t.actions[i] : .ready,
                        confirm: { confirm(i, of: t.id) },
                        set: { state in update(t.id) { $0.actions[i] = state } },
                        open: open)
                }
            } else if let f = t.failed {
                Text(f).font(Typeface.body(15)).foregroundStyle(Palette.deny)
                if t.id == turns.last?.id {
                    Button("Ask again", systemImage: "arrow.clockwise") {
                        turns.removeLast()
                        ask(t.question)
                    }
                    .buttonStyle(OutlineButtonStyle(tint: accent))
                    .font(Typeface.body(15, .semibold))
                }
            } else {
                Waiting(cancel: cancel)
            }
        }
    }

    /// The answer on a torn-off slip. An older kind of proposal waits under the
    /// perforation; the newer changes get slips of their own below.
    private func replyCard(_ r: HarmonyReply, turn t: Turn) -> some View {
        let proposes = t.done == nil && r.propose != nil && r.propose?.intent != "navigate"
        return VStack(alignment: .leading, spacing: 12) {
            Text(r.answer)
                .font(Typeface.body(17))
                .lineSpacing(2)
                .foregroundStyle(Palette.ink)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            if let detail = r.detail, !detail.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(detail.enumerated()), id: \.offset) { _, d in
                        SlipRule()
                        SlipLine(label: d.label) { figure(d.amountMinor) }
                    }
                }
            }
            if !r.sources.isEmpty || r.via == "model" { provenance(r) }
            if proposes {
                SlipRule()
                Text("Nothing changes until you confirm.")
                    .font(Typeface.body(13))
                    .foregroundStyle(Palette.ink3)
            }
            if let done = t.done {
                SlipRule()
                DoneStamp(text: done)
            } else if let p = r.propose {
                if let refused = t.refused {
                    Text(refused).font(Typeface.body(15)).foregroundStyle(Palette.deny)
                }
                proposalActions(p, turn: t)
            } else if let describe = r.describe {
                Button {
                    AppRoutes.shared.describe = describe
                    dismiss()
                } label: { Label("Open the new purchase form", systemImage: "plus") }
                    .buttonStyle(OutlineButtonStyle(tint: accent))
                    .font(Typeface.body(15, .semibold))
            }
        }
        .slip()
    }

    /// Where the answer came from, in small print.
    private func provenance(_ r: HarmonyReply) -> some View {
        var seen = Set<String>()
        let looked = r.sources.map(\.label).filter { seen.insert($0).inserted }
        return VStack(alignment: .leading, spacing: 4) {
            SlipRule().padding(.bottom, 4)
            if !looked.isEmpty {
                Overline(text: "Looked at")
                ForEach(looked, id: \.self) { label in
                    Text(label).font(Typeface.body(13)).foregroundStyle(Palette.ink3)
                }
            }
            if r.via == "model" {
                Text("Written with your household's model.")
                    .font(Typeface.body(13))
                    .foregroundStyle(Palette.ink3)
                    .padding(.top, looked.isEmpty ? 0 : 8)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func figure(_ minor: String) -> some View {
        Text(Format.money(Int(minor) ?? 0, me.workspace.currency))
            .font(Typeface.body(16, .semibold))
            .monospacedDigit()
            .foregroundStyle(Palette.ink)
    }

    @ViewBuilder
    private func proposalActions(_ p: HarmonyProposal, turn t: Turn) -> some View {
        if p.intent == "navigate", let target = p.target {
            Button {
                open(target)
            } label: { Label("Open \(target.capitalized)", systemImage: "arrow.right") }
                .buttonStyle(OutlineButtonStyle(tint: accent))
                .font(Typeface.body(15, .semibold))
        } else {
            Button {
                execute(p, of: t.id)
            } label: {
                HStack(spacing: 8) {
                    if t.acting { ProgressView().tint(Palette.paper) }
                    Text(t.refused == nil ? confirmLabel(p) : "Try again")
                }
            }
            .buttonStyle(InkButtonStyle())
            .disabled(t.acting)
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

    /// At the largest sizes only a word fits.
    private var placeholder: String {
        if typeSize.isAccessibilitySize { return "Ask…" }
        return turns.isEmpty ? "Ask Harmony…" : "Ask a follow-up…"
    }

    private var askBar: some View {
        HStack(spacing: 10) {
            TextField(placeholder, text: $query, axis: .vertical)
                .font(Typeface.body(17))
                .lineLimit(1...(typeSize.isAccessibilitySize ? 2 : 4))
                .focused($focused)
                .submitLabel(.send)
                .onSubmit { ask(query) }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Palette.surface))
                .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Palette.hairlineStrong))
            Button { ask(query) } label: {
                Image(systemName: "arrow.up").font(.system(size: 17, weight: .semibold)).frame(width: 30, height: 30)
            }
            .buttonStyle(.glassProminent)
            .disabled(query.trimmingCharacters(in: .whitespaces).isEmpty || asking != nil)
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

    private func update(_ id: Turn.ID, _ change: (inout Turn) -> Void) {
        guard let i = turns.firstIndex(where: { $0.id == id }) else { return }
        change(&turns[i])
    }

    private func announce(_ text: String) {
        AccessibilityNotification.Announcement(text).post()
    }

    /// What was said before this question, for a follow-up to lean on. Text
    /// only; the server keeps the last 12 of 2000 characters, so send no more.
    private var history: [HarmonyQuestion.Said] {
        turns.flatMap { t -> [HarmonyQuestion.Said] in
            guard let r = t.reply else { return [] }
            let did = [t.done].compactMap { $0 } + t.actions.compactMap {
                if case .done(let text, _) = $0 { text } else { nil }
            }
            return [.init(role: "user", text: String(t.question.prefix(2000))),
                    .init(role: "assistant", text: String(([r.answer] + did).joined(separator: "\n").prefix(2000)))]
        }
        .suffix(12)
    }

    private func ask(_ text: String) {
        let q = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, asking == nil, let api = session.api else { return }
        let body = HarmonyQuestion(query: q, history: history)
        query = ""
        // The keyboard goes, so she's seen thinking and the answer has room.
        focused = false
        mood = .thinking
        let turn = Turn(question: q)
        turns.append(turn)
        scroll = Scroll(turn: turn.id, anchor: .bottom)
        announce("Looking through the ledger")
        asking = (turn.id, Task {
            do {
                // A model looking things up can take most of a minute.
                let r: HarmonyReply = try await api.post("harmony", json: body, timeout: 90)
                guard !Task.isCancelled else { return }
                asking = nil
                update(turn.id) {
                    $0.reply = r
                    $0.actions = r.actions.map { _ in .ready }
                }
                mood = .found
                Haptics.tap()
                // From the question down, so a long answer is read from its start.
                scroll = Scroll(turn: turn.id, anchor: .top)
                let waiting = r.actions.count
                announce(waiting == 0 ? r.answer : "\(r.answer) \(waiting) to confirm below.")
            } catch {
                guard !Task.isCancelled else { return }
                asking = nil
                session.handle(error)
                update(turn.id) { $0.failed = error.localizedDescription }
                mood = .idle
                announce(error.localizedDescription)
            }
        })
    }

    /// Stop waiting, and put the question back to be changed or asked again.
    private func cancel() {
        guard let asking else { return }
        asking.call.cancel()
        self.asking = nil
        if let i = turns.firstIndex(where: { $0.id == asking.turn }) {
            if query.isEmpty { query = turns[i].question }
            turns.remove(at: i)
        }
        mood = .idle
        announce("Cancelled")
    }

    private func startOver() {
        asking?.call.cancel()
        asking = nil
        turns = []
        query = ""
        mood = .idle
        announce("New conversation")
    }

    /// Why a confirmation didn't come back. A lost connection leaves it unknown
    /// whether the change was made, and trying again could make it twice.
    private func why(_ error: Error) -> String {
        if case APIError.transport = error {
            return "\(error.localizedDescription) It may or may not have gone through, so check before trying again."
        }
        return error.localizedDescription
    }

    private func confirm(_ i: Int, of id: Turn.ID) {
        guard let api = session.api, let t = turns.first(where: { $0.id == id }),
              let action = t.reply?.actions[i] else { return }
        switch t.actions[i] {
        case .ready where !action.destructive, .checking, .failed: break
        default: return
        }
        focused = false
        // Before anything is awaited, so there is no button left to tap twice.
        update(id) { $0.actions[i] = .working }
        let body = HarmonyConfirmation(proposal: .init(tool: action.tool, args: action.args))
        Task {
            do {
                let r: HarmonyReply = try await api.post("harmony/execute", json: body, timeout: 60)
                if r.isError || r.intent == "error" {
                    finish(i, of: id, .failed(r.answer))
                } else {
                    finish(i, of: id, .done(r.answer, target: r.target))
                    Haptics.success()
                    mood = .found
                    Push.shared.dataChanged()
                }
            } catch {
                session.handle(error)
                finish(i, of: id, .failed(why(error)))
            }
        }
    }

    private func finish(_ i: Int, of id: Turn.ID, _ state: ActionState) {
        update(id) { $0.actions[i] = state }
        switch state {
        case .done(let text, _): announce("Done. \(text)")
        case .failed(let text): announce(text)
        default: break
        }
    }

    private func execute(_ p: HarmonyProposal, of id: Turn.ID) {
        guard let api = session.api, turns.first(where: { $0.id == id })?.acting == false else { return }
        focused = false
        update(id) { $0.acting = true }
        Task {
            defer { update(id) { $0.acting = false } }
            do {
                let r: HarmonyReply = try await api.post("harmony/execute", json: ["proposal": p])
                if r.isError || r.intent == "error" {
                    update(id) { $0.refused = r.answer }
                    announce(r.answer)
                } else {
                    update(id) { $0.done = r.answer }
                    mood = .found
                    Haptics.success()
                    announce("Done. \(r.answer)")
                    Push.shared.dataChanged()
                }
            } catch {
                session.handle(error)
                update(id) { $0.refused = why(error) }
                announce(why(error))
            }
        }
    }
}

/// The blank slip while an answer is being worked out, and the way to stop it.
private struct Waiting: View {
    let cancel: () -> Void
    @State private var long = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                ProgressView()
                Text("Looking through the ledger…")
                    .font(Typeface.body(15))
                    .foregroundStyle(Palette.ink2)
            }
            if long {
                Text("Still looking. Some questions take up to a minute.")
                    .font(Typeface.body(13))
                    .foregroundStyle(Palette.ink3)
            }
            SlipRule()
            Button(action: cancel) {
                Text("Cancel")
                    .font(Typeface.body(16, .semibold))
                    .foregroundStyle(Palette.ink)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .slip()
        .task {
            try? await Task.sleep(for: .seconds(8))
            if !Task.isCancelled { long = true }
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
