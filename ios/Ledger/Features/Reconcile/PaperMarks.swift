import SwiftUI

/// The marks a statement is checked with: a pencil tick, a struck line, and
/// the sheet of paper they're made on.
extension View {
    /// A printed sheet lying on the desk.
    func paperSheet() -> some View {
        background {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(Palette.surface)
                .shadow(color: .black.opacity(0.14), radius: 14, y: 8)
                .shadow(color: .black.opacity(0.08), radius: 1, y: 1)
        }
        .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Palette.hairline))
    }
}

nonisolated struct TickShape: Shape {
    func path(in r: CGRect) -> Path {
        Path { p in
            p.move(to: CGPoint(x: r.minX + r.width * 0.08, y: r.minY + r.height * 0.56))
            p.addQuadCurve(to: CGPoint(x: r.minX + r.width * 0.37, y: r.minY + r.height * 0.86),
                           control: CGPoint(x: r.minX + r.width * 0.24, y: r.minY + r.height * 0.66))
            p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY + r.height * 0.04),
                           control: CGPoint(x: r.minX + r.width * 0.56, y: r.minY + r.height * 0.42))
        }
    }
}

/// A line ruled through by hand: not quite level.
nonisolated struct StrikeShape: Shape {
    func path(in r: CGRect) -> Path {
        Path { p in
            p.move(to: CGPoint(x: r.minX, y: r.midY + 1.5))
            p.addCurve(to: CGPoint(x: r.maxX, y: r.midY - 2),
                       control1: CGPoint(x: r.minX + r.width * 0.3, y: r.midY - 1.5),
                       control2: CGPoint(x: r.minX + r.width * 0.7, y: r.midY + 1))
        }
    }
}

/// A pencil stroke, drawn on when it has just been made (`fresh`), already
/// there otherwise.
struct Pencilled<S: Shape>: View {
    let shape: S
    var color: Color = Palette.ink2
    var width: CGFloat = 2.6
    var fresh = false

    @Environment(\.accessibilityReduceMotion) private var still
    @State private var drawn: CGFloat = 0

    var body: some View {
        shape
            .trim(from: 0, to: drawn)
            .stroke(color.opacity(0.92), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
            .accessibilityHidden(true)
            .onAppear {
                if fresh, !still {
                    withAnimation(.easeOut(duration: 0.34).delay(0.1)) { drawn = 1 }
                } else {
                    drawn = 1
                }
            }
    }
}

/// Ruled through in pencil, line by line however the text wraps.
private struct PencilStrike: TextRenderer {
    var progress: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        for line in layout {
            context.draw(line)
            let b = line.typographicBounds
            // Through the middle of the small letters.
            let box = CGRect(x: b.rect.minX - 2, y: b.origin.y - b.ascent * 0.32 - 4, width: b.width + 4, height: 8)
            context.stroke(StrikeShape().path(in: box).trimmedPath(from: 0, to: progress),
                           with: .color(Palette.ink2), style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
        }
    }
}

private struct Struck: ViewModifier {
    let on: Bool
    let fresh: Bool
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var drawn: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .textRenderer(PencilStrike(progress: on ? drawn : 0))
            .onAppear { draw() }
            .onChange(of: on) { draw() }
    }

    private func draw() {
        guard on else { return drawn = 0 }
        if fresh, !still {
            drawn = 0
            withAnimation(.easeOut(duration: 0.34).delay(0.1)) { drawn = 1 }
        } else {
            drawn = 1
        }
    }
}

extension View {
    func struck(_ on: Bool, fresh: Bool) -> some View { modifier(Struck(on: on, fresh: fresh)) }
}

/// The box beside a line: empty while it waits, dashed when there's a match to
/// agree to, ticked when it's checked off.
struct MarkBox: View {
    enum Mark { case waiting, proposed, ticked, hidden, struck }
    let mark: Mark
    var fresh = false
    @ScaledMetric(relativeTo: .body) private var side: CGFloat = 22

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 3)
                .strokeBorder(mark == .proposed ? Palette.approve : Palette.hairlineStrong,
                              style: StrokeStyle(lineWidth: 1.5, dash: mark == .proposed ? [3.5, 3] : []))
            switch mark {
            case .ticked: Pencilled(shape: TickShape(), fresh: fresh).frame(width: side * 1.2, height: side * 1.15).offset(x: 3, y: -4)
            case .hidden: Pencilled(shape: TickShape(), color: Palette.seal, fresh: fresh).frame(width: side * 1.2, height: side * 1.15).offset(x: 3, y: -4)
            case .struck: Pencilled(shape: StrikeShape(), fresh: fresh).frame(width: side * 0.7, height: 8)
            default: EmptyView()
            }
        }
        .frame(width: side, height: side)
        .accessibilityHidden(true)
    }
}

/// The pencil lying where you're up to.
struct RestingPencil: View {
    var body: some View {
        Image("desk-pencil")
            .resizable()
            .scaledToFit()
            .frame(maxWidth: 210)
            .frame(maxWidth: .infinity, alignment: .trailing)
            .accessibilityHidden(true)
            .allowsHitTesting(false)
    }
}

/// Closing a statement, as it's done on paper: the walnut stamp comes down on
/// the foot of the sheet and lifts to leave its mark. CLOSED if lines are still
/// unexplained, RECONCILED if none are.
struct ClosingStamp: View {
    let closed: Bool
    let clean: Bool

    private enum Step { case away, down, lifted }

    @Environment(\.accessibilityReduceMotion) private var still
    @State private var step = Step.away
    @State private var stamping = false
    @State private var inked: Bool

    init(closed: Bool, clean: Bool) {
        self.closed = closed
        self.clean = clean
        _inked = State(initialValue: closed)
    }

    private var word: String { clean ? "RECONCILED" : "CLOSED" }

    var body: some View {
        ZStack {
            if inked {
                Text(word)
                    .font(.custom("AtkinsonHyperlegible-Bold", fixedSize: 32))
                    .tracking(2)
                    .foregroundStyle(Palette.approve)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 10)
                    .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Palette.approve, lineWidth: 4.5))
                    .mask { Worn() }
                    .rotationEffect(.degrees(-6))
                    .accessibilityLabel(clean ? "Reconciled" : "Closed")
                    .transition(.opacity)
            } else {
                Text("Stamped here when you close it")
                    .font(Typeface.body(13))
                    .foregroundStyle(Palette.ink4)
                    .multilineTextAlignment(.center)
                    .padding(10)
                    .frame(maxWidth: 260)
                    .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Palette.hairlineStrong, style: StrokeStyle(lineWidth: 1.5, dash: [6, 5])))
                    .rotationEffect(.degrees(-3))
            }
        }
        .frame(maxWidth: .infinity, minHeight: 78)
        .overlay {
            if stamping {
                Image("stamp")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 330, height: 330)
                    // Its foot, not its middle, lands on the mark.
                    .offset(y: step == .down ? -60 : -700)
                    .rotationEffect(.degrees(step == .down ? 0 : step == .away ? -10 : 9))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .onChange(of: closed) { _, now in
            if now { Task { await press() } } else { withAnimation(.easeOut(duration: 0.25)) { inked = false } }
        }
    }

    private func press() async {
        if still {
            Haptics.success()
            withAnimation(.easeOut(duration: 0.2)) { inked = true }
            return
        }
        step = .away
        stamping = true
        try? await Task.sleep(for: .milliseconds(30))
        await withCheckedContinuation { landed in
            withAnimation(.easeIn(duration: 0.24), completionCriteria: .logicallyComplete) { step = .down } completion: { landed.resume() }
        }
        Haptics.thud()
        inked = true
        try? await Task.sleep(for: .milliseconds(170))
        withAnimation(.easeIn(duration: 0.34)) { step = .lifted }
        try? await Task.sleep(for: .milliseconds(360))
        stamping = false
    }
}

/// Where the rubber didn't bite.
private struct Worn: View {
    var body: some View {
        Canvas { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.black))
            ctx.blendMode = .destinationOut
            var seed: UInt64 = 11
            func next() -> CGFloat {
                seed = seed &* 6364136223846793005 &+ 1442695040888963407
                return CGFloat(seed >> 40) / CGFloat(1 << 24)
            }
            for _ in 0..<320 {
                let r = 0.4 + next() * next() * 2
                let at = CGPoint(x: next() * size.width, y: next() * size.height)
                ctx.fill(Path(ellipseIn: CGRect(x: at.x, y: at.y, width: r * 2, height: r * 1.6)), with: .color(.black.opacity(0.8)))
            }
        }
    }
}
