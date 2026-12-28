import SwiftUI

/// Coins that drop in when what a pail, a pig or a stack holds goes up.
struct CoinDrop: ViewModifier {
    /// Any figure for what's held: coins fall when it rises.
    let value: Int
    /// Where they land, as a share of the object's height.
    var mouth: CGFloat = 0.42
    /// Held back this long, for a sheet on its way down to get out of the way.
    var after: Double = 0

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var run = 0

    private struct Fall {
        var y: CGFloat = 0
        var seen: Double = 0
    }

    func body(content: Content) -> some View {
        content
            .overlay {
                GeometryReader { geo in
                    ForEach(0..<3, id: \.self) { i in
                        let wait = after + 0.05 + Double(i) * 0.11
                        let side = [-0.1, 0.11, 0.0][i]
                        Image("coin")
                            .resizable()
                            .frame(width: geo.size.width * 0.19, height: geo.size.width * 0.19)
                            .rotationEffect(.degrees([-24, 31, 8][i]))
                            .position(x: geo.size.width * (0.5 + side), y: 0)
                            .keyframeAnimator(initialValue: Fall(), trigger: run) { coin, v in
                                coin.offset(y: v.y * geo.size.height).opacity(v.seen)
                            } keyframes: { _ in
                                KeyframeTrack(\.y) {
                                    // From just over the rim: any higher crosses the figures above.
                                    MoveKeyframe(0.02)
                                    LinearKeyframe(0.02, duration: wait)
                                    CubicKeyframe(mouth, duration: 0.42, startVelocity: 0)
                                }
                                KeyframeTrack(\.seen) {
                                    MoveKeyframe(0)
                                    LinearKeyframe(0, duration: wait)
                                    LinearKeyframe(1, duration: 0.06)
                                    LinearKeyframe(1, duration: 0.3)
                                    LinearKeyframe(0, duration: 0.08)
                                }
                            }
                    }
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            .onChange(of: value) { old, new in
                if new > old && !reduceMotion { run += 1 }
            }
    }
}

extension View {
    func coinDrop(_ value: Int, mouth: CGFloat = 0.42, after: Double = 0) -> some View {
        modifier(CoinDrop(value: value, mouth: mouth, after: after))
    }
}

/// An allowance: a person's own money, in a clear piggy bank of their colour
/// (`scripts/render/plan.py`). Full is one whole top-up, or more.
struct PigImage: View {
    let color: Color
    let share: Double

    var body: some View {
        Image("pig-\(PailImage.tint(color))-\(level)")
            .resizable()
            .scaledToFit()
            .accessibilityHidden(true)
    }

    /// Quarters; empty and full only when exactly so.
    private var level: Int {
        share <= 0 ? 0 : share >= 1 ? 100 : min(75, max(1, Int((share * 4).rounded())) * 25)
    }

    /// How much of the last top-up is still there.
    static func share(held: Int, topUp: Int) -> Double {
        guard held > 0 else { return 0 }
        return topUp > 0 ? min(1, Double(held) / Double(topUp)) : 0.4
    }
}

/// A card tag tied to an empty pail that has been drawn past empty.
struct OverdrawnTag: View {
    var body: some View {
        Text("Overdrawn")
            .font(Typeface.body(14, .bold, relativeTo: .subheadline))
            .foregroundStyle(Palette.deny)
            .lineLimit(1)
            .fixedSize()
            .padding(.leading, 20)
            .padding(.trailing, 10)
            .padding(.vertical, 6)
            .background {
                TagShape()
                    .fill(Palette.surface)
                    .stroke(Palette.hairlineStrong, lineWidth: 1)
                    .shadow(color: .black.opacity(0.18), radius: 3, y: 2)
            }
            .overlay(alignment: .leading) {
                Circle().strokeBorder(Palette.ink4, lineWidth: 1.5).frame(width: 7, height: 7).padding(.leading, 8)
            }
            .rotationEffect(.degrees(-7))
    }
}

private nonisolated struct TagShape: Shape {
    func path(in r: CGRect) -> Path {
        let cut = min(12, r.height / 2)
        return Path { p in
            p.move(to: CGPoint(x: r.minX + cut, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
            p.addLine(to: CGPoint(x: r.minX + cut, y: r.maxY))
            p.addLine(to: CGPoint(x: r.minX, y: r.midY))
            p.closeSubpath()
        }
    }
}
