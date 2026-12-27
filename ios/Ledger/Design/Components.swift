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
    /// A category or bucket colour washes the tile, as on the web's Plan rows.
    var tint: Color? = nil
    var symbolColor: Color? = nil

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
            .fill(tint.map { $0.opacity(0.2) } ?? Palette.surface2)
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
                        .foregroundStyle(symbolColor ?? Palette.ink3)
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

/// The statement every money page opens on: an overline, one big figure, a
/// line of context, and whatever the page draws under it. A faint wash of the
/// page's colour in the top corner, as the web's HeroCard has.
struct HeroCard<Content: View>: View {
    let overline: String
    var glow: Color = Palette.ink4
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Overline(text: overline)
            content
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
            shape.fill(Palette.surface)
                .overlay(
                    RadialGradient(colors: [glow.opacity(0.16), .clear], center: .topTrailing,
                                   startRadius: 0, endRadius: 280)
                        .clipShape(shape))
                .shadow(color: Palette.ink.opacity(0.06), radius: 14, y: 6)
        }
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Palette.hairline))
    }
}

/// The hero's big number, in the display face.
struct HeroFigure: View {
    let minor: Int
    let currency: String
    var color: Color = Palette.ink

    var body: some View {
        Text(Format.money(minor, currency))
            .font(Typeface.display(48))
            .monospacedDigit()
            .foregroundStyle(color)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .contentTransition(.numericText(value: Double(minor)))
            .padding(.top, 6)
    }
}

/// A figure standing alone on the canvas: the currency sign raised, the cents
/// small and quiet, so the whole units are what's read across a room.
struct SplitFigure: View {
    let minor: Int
    let currency: String
    @ScaledMetric(relativeTo: .largeTitle) private var lift: CGFloat = 22

    var body: some View {
        Text(figure)
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .contentTransition(.numericText(value: Double(minor)))
            .accessibilityLabel(Format.money(minor, currency))
    }

    /// Styled by what each part is, not by position: "€" may trail, and yen has no cents.
    private var figure: AttributedString {
        var s = Format.parts(minor, currency)
        for run in s.runs {
            let range = run.range
            if run.numberSymbol == .currency {
                s[range].font = Typeface.display(34)
                s[range].baselineOffset = lift
                s[range].foregroundColor = Palette.ink
            } else if run.numberSymbol == .decimalSeparator || run.numberPart == .fraction {
                s[range].font = Typeface.display(34)
                s[range].foregroundColor = Palette.ink3
            } else {
                s[range].font = Typeface.display(68)
                s[range].foregroundColor = Palette.ink
            }
        }
        return s
    }
}

/// A whole split into its parts, side by side in each part's colour.
struct Ribbon: View {
    struct Part: Identifiable {
        let id: String
        let color: Color
        let minor: Int
        var dimmed = false
    }
    let parts: [Part]
    var height: CGFloat = 10

    var body: some View {
        let shown = parts.filter { $0.minor > 0 }
        let total = max(1, shown.reduce(0) { $0 + $1.minor })
        GeometryReader { geo in
            let gaps = CGFloat(max(0, shown.count - 1)) * 2
            HStack(spacing: 2) {
                ForEach(shown) { p in
                    Capsule()
                        .fill(p.color)
                        .opacity(p.dimmed ? 0.25 : 1)
                        .frame(width: max(height * 0.6, (geo.size.width - gaps) * CGFloat(p.minor) / CGFloat(total)))
                }
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// Rows on a raised card, with hairlines between them: the web's `.card`.
struct CardStack<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) {
            Group(subviews: content) { rows in
                ForEach(Array(rows.enumerated()), id: \.offset) { i, row in
                    if i > 0 { Rule().padding(.leading, 72) }
                    row
                }
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Palette.surface)
                .shadow(color: Palette.ink.opacity(0.05), radius: 10, y: 4)
        )
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Palette.hairline))
    }
}

/// A section's overline with an optional count chip and trailing control.
struct SectionHeader<Trailing: View>: View {
    let title: String
    var count: Int? = nil
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack {
            Overline(text: title)
            Spacer()
            trailing
            if let count {
                Text("\(count)")
                    .font(Typeface.body(13, .semibold))
                    .monospacedDigit()
                    .foregroundStyle(Palette.ink3)
                    .frame(minWidth: 26, minHeight: 26)
                    .background(Circle().fill(Palette.surface2))
            }
        }
        .padding(.horizontal, 4)
    }
}

extension SectionHeader where Trailing == EmptyView {
    init(title: String, count: Int? = nil) {
        self.init(title: title, count: count) { EmptyView() }
    }
}

/// A small state label beside a name: Paused, To confirm, Overdrawn.
struct StateChip: View {
    let text: String
    var color: Color = Palette.ink3
    var filled = false

    var body: some View {
        Text(text)
            .font(Typeface.body(12, .semibold, relativeTo: .caption))
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(filled ? color.opacity(0.14) : Palette.surface2))
    }
}
