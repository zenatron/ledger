import SwiftUI

/// Tracked-out uppercase section marker — the printed ledger's overline.
struct Overline: View {
    let text: String
    var color: Color = Palette.ink3

    var body: some View {
        Text(text.uppercased())
            .font(Typeface.body(12, .semibold, relativeTo: .caption))
            .tracking(1.8)
            .foregroundStyle(color)
    }
}

/// A hairline rule, the row separator of a printed statement.
struct Rule: View {
    var strong = false
    @Environment(\.displayScale) private var scale
    var body: some View {
        Rectangle()
            .fill(strong ? Palette.hairlineStrong : Palette.hairline)
            .frame(height: 1.5 / scale)
    }
}

/// The black pill on cream: ink is the primary action colour, not the accent.
struct InkButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Typeface.body(18, .semibold, relativeTo: .headline))
            .foregroundStyle(Palette.paper)
            .frame(maxWidth: .infinity, minHeight: 54)
            .background(Capsule().fill(Palette.ink))
            .opacity(configuration.isPressed ? 0.82 : 1)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.14), value: configuration.isPressed)
    }
}

/// An outlined pill for the secondary choice (Deny), tinted by its role.
struct OutlineButtonStyle: ButtonStyle {
    var tint: Color = Palette.ink
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Typeface.body(18, .semibold, relativeTo: .headline))
            .foregroundStyle(tint)
            .padding(.horizontal, 26)
            .frame(minHeight: 54)
            .background(Capsule().fill(Palette.surface))
            .overlay(Capsule().strokeBorder(Palette.hairlineStrong, lineWidth: 1))
            .opacity(configuration.isPressed ? 0.75 : 1)
            .animation(.easeOut(duration: 0.14), value: configuration.isPressed)
    }
}

/// The rounded tile a ledger row leads with: the category's emoji, or a bag.
struct CategoryTile: View {
    let emoji: String?
    var symbol: String = "bag"
    var size: CGFloat = 44

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
            .fill(Palette.surface2)
            .overlay(
                RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
                    .strokeBorder(Palette.hairline, lineWidth: 1)
            )
            .overlay {
                if let emoji, !emoji.isEmpty {
                    Text(emoji).font(.system(size: size * 0.46))
                } else {
                    Image(systemName: symbol)
                        .font(.system(size: size * 0.4, weight: .regular))
                        .foregroundStyle(Palette.ink3)
                }
            }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// The workspace's square monogram, filled with its accent.
struct WorkspaceMark: View {
    let name: String
    let accent: Color
    var size: CGFloat = 32

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
            .fill(accent)
            .overlay(
                Text(String(name.prefix(1)).uppercased())
                    .font(Typeface.display(size * 0.5))
                    .foregroundStyle(.white)
            )
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

extension View {
    /// The paper canvas behind a whole screen.
    func paperBackground() -> some View {
        background(Palette.paper.ignoresSafeArea())
    }
}
