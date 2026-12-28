import SwiftUI

/// Where one proposed change stands. Only `ready`, `checking` and `failed` can
/// be confirmed, so a second tap has nothing to send.
enum ActionState: Equatable {
    case ready
    /// A destructive one, asked about a second time.
    case checking
    case working
    case done(String, target: String?)
    case failed(String)
    case setAside
}

/// One change on its own slip: what it will do, line by line, and the yes or
/// not now. Nothing on it is the model's own wording.
struct ActionSlip: View {
    let action: HarmonyAction
    let state: ActionState
    let confirm: () -> Void
    let set: (ActionState) -> Void
    let open: (String) -> Void

    @Environment(\.ledgerAccent) private var accent

    var body: some View {
        if state == .setAside { setAside } else { slip }
    }

    private var slip: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                if action.destructive, !isDone {
                    Overline(text: "Takes something away", color: Palette.pending)
                }
                Text(action.title)
                    .font(Typeface.display(21, relativeTo: .title3))
                    .foregroundStyle(Palette.ink)
                    .accessibilityAddTraits(.isHeader)
            }
            if !action.lines.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(action.lines.enumerated()), id: \.offset) { _, line in
                        SlipRule()
                        SlipLine(label: line.label) {
                            Text(line.value)
                                .font(Typeface.body(16, .semibold))
                                .monospacedDigit()
                                .foregroundStyle(Palette.ink)
                        }
                    }
                }
            }
            SlipRule()
            footer
        }
        .slip()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(action.title)
    }

    private var isDone: Bool { if case .done = state { true } else { false } }

    @ViewBuilder
    private var footer: some View {
        switch state {
        case .ready:
            note("Nothing changes until you confirm.")
            if action.destructive {
                // The first tap only asks again, so it doesn't wear the ink.
                Button { set(.checking) } label: { wide(action.confirmLabel) }
                    .buttonStyle(OutlineButtonStyle())
                    .accessibilityHint("\(action.title). Asks once more first.")
                notNow
            } else {
                yes(action.confirmLabel)
                notNow
            }
        case .checking:
            Text("Read the slip once more before you go ahead.")
                .font(Typeface.body(15, .semibold))
                .foregroundStyle(Palette.pending)
            yes("Yes, go ahead")
            notNow
        case .working:
            HStack(spacing: 10) {
                ProgressView()
                Text("Working…").font(Typeface.body(16, .semibold)).foregroundStyle(Palette.ink2)
            }
            .frame(maxWidth: .infinity, minHeight: 54)
            .accessibilityElement(children: .combine)
        case .done(let text, let target):
            DoneStamp(text: text)
            if let target, let name = Self.places[target] {
                Button { open(target) } label: { Label("Open \(name)", systemImage: "arrow.right") }
                    .buttonStyle(OutlineButtonStyle(tint: accent))
                    .font(Typeface.body(15, .semibold))
            }
        case .failed(let message):
            Text(message)
                .font(Typeface.body(15))
                .foregroundStyle(Palette.deny)
            yes("Try again")
            notNow
        case .setAside:
            EmptyView()
        }
    }

    /// The screens the app can jump to, by the server's names for them.
    static let places = ["purchases": "Ledger", "analytics": "Activity", "buckets": "Plan",
                         "recurring": "Plan", "income": "Income"]

    private func note(_ text: String) -> some View {
        Text(text).font(Typeface.body(13)).foregroundStyle(Palette.ink3)
    }

    private func wide(_ text: String) -> some View {
        Text(text).multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.vertical, 6)
    }

    private func yes(_ label: String) -> some View {
        Button(action: confirm) { wide(label).padding(.horizontal, 16) }
            .buttonStyle(InkButtonStyle())
            .accessibilityHint(action.title)
    }

    private var notNow: some View {
        Button { set(.setAside) } label: {
            Text("Not now")
                .font(Typeface.body(16, .semibold))
                .foregroundStyle(Palette.ink3)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Leaves \(action.title) undone")
    }

    /// Put down, not thrown away: it can be picked up again.
    private var setAside: some View {
        ViewThatFits(in: .horizontal) {
            HStack { left; Spacer(); again }
            VStack(alignment: .leading, spacing: 0) { left; again }
        }
        .padding(.horizontal, 4)
    }

    private var left: some View {
        Text("Left as it was: \(action.title)")
            .font(Typeface.body(14))
            .foregroundStyle(Palette.ink3)
    }

    private var again: some View {
        Button("Show again") { set(.ready) }
            .font(Typeface.body(14, .semibold))
            .foregroundStyle(accent)
            .frame(minHeight: 44)
    }
}

/// A label and its figure on one printed line, stacked when they can't share it.
struct SlipLine<Value: View>: View {
    let label: String
    @ViewBuilder var value: Value

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline) {
                name.lineLimit(1)
                Spacer(minLength: 12)
                value.lineLimit(1)
            }
            VStack(alignment: .leading, spacing: 2) {
                name
                value
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 9)
        .accessibilityElement(children: .combine)
    }

    private var name: some View {
        Text(label).font(Typeface.body(15)).foregroundStyle(Palette.ink2)
    }
}

/// The rubber stamp on a change that went through, and what the server says it did.
struct DoneStamp: View {
    let text: String
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var landed = false

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { stamp; said.frame(minWidth: 180, alignment: .leading) }
            VStack(alignment: .leading, spacing: 10) { stamp; said }
        }
        .foregroundStyle(Palette.approve)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Done. \(text)")
        .onAppear {
            withAnimation(still ? nil : .easeOut(duration: 0.18)) { landed = true }
        }
    }

    private var stamp: some View {
        Text("DONE")
            .font(.custom(Typeface.displayBold, size: 18, relativeTo: .headline))
            .tracking(2)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Palette.approve, lineWidth: 3))
            .rotationEffect(.degrees(-7))
            .scaleEffect(landed || still ? 1 : 1.35)
            .opacity(landed || still ? 1 : 0)
    }

    private var said: some View {
        Text(text).font(Typeface.body(15))
    }
}

extension View {
    /// The torn-off paper Harmony writes on.
    func slip() -> some View {
        padding(18)
            .padding(.bottom, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(SlipShape().fill(Palette.surface).shadow(color: .black.opacity(0.13), radius: 10, y: 5))
    }
}
