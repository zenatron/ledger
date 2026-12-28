import SwiftUI

/// What the stamp says.
enum Verdict {
    case approved, denied

    var word: String { self == .approved ? "APPROVED" : "DENIED" }
    var color: Color { self == .approved ? Palette.approve : Palette.deny }
}

/// Deciding, as it's done on paper: the stamp comes down, and lifts to leave
/// its mark. Runs each time `trigger` goes up, once the server has agreed.
struct ApprovalStamp: View {
    let trigger: Int
    /// Where the page's last line ends, in global coordinates. The mark goes on
    /// the clear paper below it, or as low as it fits when there isn't any.
    let contentEnd: CGFloat
    var verdict = Verdict.approved
    /// The ink is about to fade: whatever the page shows of the decision can take over.
    var onDone: () -> Void = {}

    /// Half the mark's height, tilt included, and a little air.
    static let reach: CGFloat = 92

    private enum Step { case away, down, lifted }

    @Environment(\.accessibilityReduceMotion) private var still
    @State private var step = Step.away
    @State private var inked = false
    @State private var showing = false

    var body: some View {
        GeometryReader { page in
            let lowest = page.size.height - Self.reach
            let y = min(lowest, max(Self.reach, contentEnd - page.frame(in: .global).minY + Self.reach))
            marks(at: y).position(x: page.size.width / 2, y: y)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onChange(of: trigger) { Task { await press() } }
    }

    private func marks(at y: CGFloat) -> some View {
        ZStack {
            if inked {
                StampMark(verdict: verdict)
                    .background(RoundedRectangle(cornerRadius: 24).fill(Palette.paper.opacity(0.9)).blur(radius: 14))
                    .transition(.opacity)
            }
            if showing {
                Image("stamp")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 430, height: 430)
                    // Its foot, not its middle, lands on the mark.
                    .offset(y: step == .down ? -78 : -(y + 420))
                    .rotationEffect(.degrees(step == .down ? 0 : step == .away ? -10 : 9))
            }
        }
    }

    private func press() async {
        if still {
            haptic()
            withAnimation(.easeOut(duration: 0.2)) { inked = true }
        } else {
            step = .away
            showing = true
            try? await Task.sleep(for: .milliseconds(30))
            // Ink only once it has landed.
            await withCheckedContinuation { landed in
                withAnimation(.easeIn(duration: 0.24), completionCriteria: .logicallyComplete) { step = .down } completion: { landed.resume() }
            }
            haptic()
            inked = true
            try? await Task.sleep(for: .milliseconds(170))
            withAnimation(.easeIn(duration: 0.34)) { step = .lifted }
            try? await Task.sleep(for: .milliseconds(360))
            showing = false
        }
        try? await Task.sleep(for: .milliseconds(1300))
        // The page's own mark comes up first, under the wet one, so it never blinks.
        onDone()
        withAnimation(.easeOut(duration: 0.45)) { inked = false }
    }

    private func haptic() { verdict == .approved ? Haptics.success() : Haptics.warning() }
}

/// What the rubber leaves: heavy where it bit, thin where it didn't.
struct StampMark: View {
    let verdict: Verdict
    var date = Date.now

    var body: some View {
        VStack(spacing: 2) {
            Text(verdict.word).font(.custom("AtkinsonHyperlegible-Bold", fixedSize: 38)).tracking(2)
            Text(date.formatted(.dateTime.month(.abbreviated).day().year()).uppercased())
                .font(.custom("AtkinsonHyperlegible-Bold", fixedSize: 15)).tracking(3)
        }
        .foregroundStyle(verdict.color)
        .padding(.horizontal, 22)
        .padding(.vertical, 12)
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(verdict.color, lineWidth: 5))
        .mask {
            Canvas { ctx, size in
                ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.black))
                ctx.blendMode = .destinationOut
                var seed: UInt64 = 7
                func next() -> CGFloat {
                    seed = seed &* 6364136223846793005 &+ 1442695040888963407
                    return CGFloat(seed >> 40) / CGFloat(1 << 24)
                }
                for _ in 0..<420 {
                    let r = 0.4 + next() * next() * 2.2
                    let at = CGPoint(x: next() * size.width, y: next() * size.height)
                    ctx.fill(Path(ellipseIn: CGRect(x: at.x, y: at.y, width: r * 2, height: r * 1.6)), with: .color(.black.opacity(0.85)))
                }
            }
        }
        .padding(18)
        .rotationEffect(.degrees(-8))
        .fixedSize()
    }
}
