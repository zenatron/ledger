import SwiftUI

// Badges, tickets and stamps: the paper things of Settings.

/// Something you can pick up sinks a little under the finger.
struct LiftStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// A name badge on its clip: a band in the colour of the role, the name large,
/// and under it whatever rule they live by.
struct NameBadge<Terms: View>: View {
    let name: String
    let role: String
    let band: Color
    @ViewBuilder var terms: Terms

    var body: some View {
        let card = RoundedRectangle(cornerRadius: 14, style: .continuous)
        VStack(spacing: 0) {
            Text(role.uppercased())
                .font(Typeface.body(12, .bold, relativeTo: .caption))
                .tracking(2)
                .foregroundStyle(Palette.paper)
                .frame(maxWidth: .infinity)
                .padding(.top, 20)
                .padding(.bottom, 8)
                .background(band)
            VStack(spacing: 6) {
                Text(name)
                    .font(Typeface.display(22, relativeTo: .title3))
                    .foregroundStyle(Palette.ink)
                Rule()
                terms
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, 10)
            .padding(.top, 10)
            .padding(.bottom, 14)
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.surface)
        .clipShape(card)
        .overlay(card.strokeBorder(Palette.hairline))
        .shadow(color: .black.opacity(0.12), radius: 6, y: 4)
        .overlay(alignment: .top) { Miniature(name: "clip", size: 62).offset(y: -32) }
        .padding(.top, 14)
        .contentShape(Rectangle())
    }
}

/// A rubber stamp's mark.
struct RubberStamp: View {
    let text: String
    var color: Color = Palette.deny

    var body: some View {
        Text(text.uppercased())
            .font(Typeface.display(13, relativeTo: .caption))
            .tracking(1.5)
            .foregroundStyle(color)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(color, lineWidth: 2))
            .rotationEffect(.degrees(-4))
            .padding(.top, 2)
    }
}

/// A ticket: two notches where the stub tears off, `stub` points from the right.
nonisolated struct TicketShape: Shape {
    var stub: CGFloat
    var notch: CGFloat = 9

    func path(in r: CGRect) -> Path {
        let x = r.maxX - stub
        var p = Path(roundedRect: r, cornerRadius: 10)
        for y in [r.minY, r.maxY] {
            p = p.subtracting(Path(ellipseIn: CGRect(x: x - notch, y: y - notch, width: notch * 2, height: notch * 2)))
        }
        return p
    }
}

/// An open invite: the code printed large, and a stub to hand it over.
struct InviteTicket: View {
    let code: String
    let household: String?
    let expires: Date?
    let fresh: Bool

    private let stub: CGFloat = 70

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Admit one\(household.map { " to \($0)" } ?? "")".uppercased())
                    .font(Typeface.body(11, .bold, relativeTo: .caption2))
                    .tracking(1.4)
                    .foregroundStyle(Stock.faint)
                Text(code)
                    .font(.system(size: 26, weight: .bold, design: .monospaced))
                    .tracking(3)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .foregroundStyle(Stock.ink)
                    .textSelection(.enabled)
                Text([fresh ? "Just made" : nil, expires.map { "Expires \(Format.day($0))" }].compactMap { $0 }.joined(separator: " · "))
                    .font(Typeface.body(13))
                    .foregroundStyle(Stock.faint)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            ShareLink(item: "Join our Ledger with the code \(code)") {
                Image(systemName: "square.and.arrow.up")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(Stock.ink)
                    .frame(width: stub)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Share code")
        }
        .fixedSize(horizontal: false, vertical: true)
        .background {
            TicketShape(stub: stub).fill(Stock.manila).shadow(color: .black.opacity(0.14), radius: 5, y: 3)
        }
        .overlay(alignment: .trailing) {
            Path { $0.move(to: CGPoint(x: 0.5, y: 0)); $0.addLine(to: CGPoint(x: 0.5, y: 200)) }
                .stroke(Stock.faint.opacity(0.55), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                .frame(width: 1)
                .padding(.vertical, 14)
                .clipped()
                .offset(x: -stub)
                .accessibilityHidden(true)
        }
    }
}
