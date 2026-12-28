import SwiftUI

// Activity's rendered objects (`scripts/render/activity.py`).

/// The nearest of the app's ten colours, which the tubes and pins come in.
func renderTint(_ color: Color) -> String {
    let light = UITraitCollection(userInterfaceStyle: .light)
    func rgb(_ c: UIColor) -> [CGFloat] {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0
        c.getRed(&r, green: &g, blue: &b, alpha: nil)
        return [r, g, b]
    }
    let want = rgb(UIColor(color).resolvedColor(with: light))
    func distance(_ hex: String) -> CGFloat {
        guard let c = UIColor(hexString: hex) else { return .infinity }
        return zip(rgb(c), want).reduce(0) { $0 + ($1.0 - $1.1) * ($1.0 - $1.1) }
    }
    return String((ColorSwatches.accents.min { distance($0) < distance($1) } ?? "#C9700A").dropFirst())
}

/// A budget as a clear tube of coins: as many coins as the share of it spent,
/// marked where today falls. Over budget, the tube turns red.
struct CoinGauge: View {
    /// Spent over budget; above 1 is over.
    let share: Double
    let color: Color
    var today: Double? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // From the render: where the first coin starts and the room each takes.
    private static let coins = 44
    private static let left = 0.03521, step = 0.02113, aspect = 8.4524

    private var shown: Int {
        if share <= 0 { return 0 }
        if share >= 1 { return Self.coins }
        return min(Self.coins - 1, max(1, Int((share * Double(Self.coins)).rounded())))
    }

    var body: some View {
        let tint = share > 1 ? "over" : renderTint(color)
        Image("act-tube-\(tint)-empty")
            .resizable()
            .aspectRatio(Self.aspect, contentMode: .fit)
            .overlay {
                GeometryReader { geo in
                    Image("act-tube-\(tint)-full")
                        .resizable()
                        .mask(alignment: .leading) {
                            Rectangle().frame(width: shown == 0 ? 0 : geo.size.width * (Self.left + Self.step * Double(shown)))
                        }
                    if let today, today < 1 {
                        Capsule().fill(Palette.ink)
                            .frame(width: 2.5, height: geo.size.height)
                            .position(x: geo.size.width * (Self.left + Self.step * Double(Self.coins) * today), y: geo.size.height / 2)
                    }
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.24), value: shown)
            .accessibilityHidden(true)
    }
}

/// A brass balance. The beam dips toward the side that paid more than its
/// share, by how far the other side fell short, and sits level when nobody
/// owes anything.
struct BalanceScale: View {
    /// 0 is level; 1 or -1 is the other side (left or right) having paid none of its share.
    let lean: Double
    let leftCoins: Int
    let rightCoins: Int

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Level until it's first looked at, then it swings once to its place.
    @State private var seen = false

    // From the render: the frame, the pivot and the beam, in the scene's units.
    private static let wide = 5.8, tall = 3.9, centre = 1.78, pivot = 2.95, half = 1.95
    private static let pitch = cos(12 * Double.pi / 180)

    /// Never so slight that an unsettled beam reads as level.
    private var angle: Double {
        lean == 0 || !(seen || reduceMotion) ? 0 : (2.5 + 10.5 * min(1, abs(lean))) * (lean < 0 ? -1 : 1) * .pi / 180
    }

    var body: some View {
        let a = angle
        GeometryReader { geo in
            let w = geo.size.width
            let dx = Self.half * cos(a) / Self.wide * w
            let dy = Self.half * sin(a) * Self.pitch / Self.wide * w
            ZStack {
                layer("act-scale-stand")
                layer("act-scale-beam")
                    .rotationEffect(.radians(atan(tan(a) * Self.pitch)),
                                    anchor: UnitPoint(x: 0.5, y: 0.5 - (Self.pivot - Self.centre) * Self.pitch / Self.tall))
                layer("act-scale-pan-\(leftCoins)").offset(x: -dx, y: -dy)
                layer("act-scale-pan-\(rightCoins)").offset(x: dx, y: dy)
            }
        }
        .aspectRatio(Self.wide / Self.tall, contentMode: .fit)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.55), value: a)
        .onScrollVisibilityChange(threshold: 0.75) { if $0 { seen = true } }
    }

    private func layer(_ name: String) -> some View {
        // A pan's coins change at once; only the beam moves.
        Image(name).resizable().scaledToFit().contentTransition(.identity)
    }
}

/// A leaf of ledger paper: feint rules and the red margin.
struct LedgerPaper: View {
    var spacing: CGFloat = 24

    var body: some View {
        Canvas { ctx, size in
            var rules = Path()
            var y = size.height - 0.5
            while y > 0 {
                rules.move(to: CGPoint(x: 0, y: y))
                rules.addLine(to: CGPoint(x: size.width, y: y))
                y -= spacing
            }
            ctx.stroke(rules, with: .color(Palette.info.opacity(0.16)), lineWidth: 1)
            var margin = Path()
            for x in [8.0, 11.0] {
                margin.move(to: CGPoint(x: x, y: 0))
                margin.addLine(to: CGPoint(x: x, y: size.height))
            }
            ctx.stroke(margin, with: .color(Palette.deny.opacity(0.28)), lineWidth: 1)
        }
        .accessibilityHidden(true)
    }
}
