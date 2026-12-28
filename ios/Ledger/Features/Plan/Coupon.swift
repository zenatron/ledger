import SwiftUI

// Charges are bills: a bundle of perforated coupons, each with its due date
// on the stub. A paused one is stamped; an ended one has had its stub torn off.

/// One coupon: a stub, a perforation, then what it's for.
struct Coupon<Stub: View, Content: View>: View {
    static var stubWidth: CGFloat { 56 }

    @ViewBuilder var stub: Stub
    @ViewBuilder var content: Content
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(spacing: 0) {
            // Large type takes the whole width; the date goes into the words instead.
            if !typeSize.isAccessibilitySize {
                stub
                    .dynamicTypeSize(...DynamicTypeSize.xLarge)
                    .frame(width: Self.stubWidth)
                    .frame(maxHeight: .infinity)
                    .background(Palette.surface2.opacity(0.6))
                Perforation(vertical: true)
            }
            content
                .padding(.horizontal, 12)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, minHeight: 66, alignment: .leading)
        }
        .fixedSize(horizontal: false, vertical: true)
        .background(Palette.surface)
    }
}

/// The date printed on a stub.
struct StubDate: View {
    let top: String
    let big: String

    var body: some View {
        VStack(spacing: -1) {
            Text(top.uppercased())
                .font(Typeface.body(11, .bold, relativeTo: .caption2))
                .tracking(1)
                .foregroundStyle(Palette.ink3)
            Text(big)
                .font(Typeface.display(22, relativeTo: .title2))
                .monospacedDigit()
                .foregroundStyle(Palette.ink)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .padding(.horizontal, 3)
    }
}

/// A rubber stamp across a stub.
struct StubStamp: View {
    let text: String

    var body: some View {
        Text(text)
            .font(Typeface.body(11, .bold, relativeTo: .caption2))
            .foregroundStyle(Palette.pending)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 3)
            .padding(.vertical, 3)
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Palette.pending, lineWidth: 1.5))
            .rotationEffect(.degrees(-12))
    }
}

/// A row of punched dashes, down a coupon or across between two.
struct Perforation: View {
    var vertical = false

    var body: some View {
        Line(vertical: vertical)
            .stroke(Palette.hairlineStrong, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [2, 4]))
            .frame(width: vertical ? 1.5 : nil, height: vertical ? nil : 1.5)
            .accessibilityHidden(true)
    }

    private nonisolated struct Line: Shape {
        let vertical: Bool
        func path(in r: CGRect) -> Path {
            Path {
                $0.move(to: vertical ? CGPoint(x: r.midX, y: r.minY) : CGPoint(x: r.minX, y: r.midY))
                $0.addLine(to: vertical ? CGPoint(x: r.midX, y: r.maxY) : CGPoint(x: r.maxX, y: r.midY))
            }
        }
    }
}

extension View {
    /// Where one coupon tears from the one above: perforated, notched at both edges.
    func tearsFromAbove(_ on: Bool) -> some View {
        overlay(alignment: .top) {
            if on {
                ZStack {
                    Perforation().padding(.horizontal, 8)
                    HStack {
                        Circle().fill(Palette.paper).frame(width: 12, height: 12).offset(x: -6)
                        Spacer()
                        Circle().fill(Palette.paper).frame(width: 12, height: 12).offset(x: 6)
                    }
                }
                .frame(height: 12)
                .offset(y: -6)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
        .zIndex(1)
    }
}

/// Paper whose left side was torn away.
nonisolated struct TornOff: Shape {
    func path(in r: CGRect) -> Path {
        let teeth = max(3, Int(r.height / 8))
        let step = r.height / CGFloat(teeth)
        return Path { p in
            p.move(to: CGPoint(x: r.minX, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX - 10, y: r.minY))
            p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY + 10), control: CGPoint(x: r.maxX, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - 10))
            p.addQuadCurve(to: CGPoint(x: r.maxX - 10, y: r.maxY), control: CGPoint(x: r.maxX, y: r.maxY))
            p.addLine(to: CGPoint(x: r.minX, y: r.maxY))
            for i in (0..<teeth).reversed() {
                // Uneven, as a tear is.
                p.addLine(to: CGPoint(x: r.minX + CGFloat(3 + (i * 7) % 5), y: r.minY + (CGFloat(i) + 0.5) * step))
                p.addLine(to: CGPoint(x: r.minX, y: r.minY + CGFloat(i) * step))
            }
            p.closeSubpath()
        }
    }
}
