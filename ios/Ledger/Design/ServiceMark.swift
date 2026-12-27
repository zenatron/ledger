import SwiftUI

/// A service people pay for on a schedule, recognised by name. Matched on the
/// phone against a bundled set, so no one else learns what a household pays for.
nonisolated struct Brand: Sendable {
    let name: String
    let asset: String
    let hex: UInt32
    /// An everyday word ("Medium", "Target"): only a match when it's the whole name.
    let whole: Bool

    /// "Netflix (family plan)" → Netflix; "Notional" → nothing.
    static func match(_ label: String) -> Brand? {
        let words = label.lowercased()
            .split { !$0.isLetter && !$0.isNumber }
            .joined(separator: " ")
        return all.first { $0.whole ? words == $0.name : " \(words) ".contains(" \($0.name) ") }
    }

    /// The glyph is black on a pale brand colour, white on the rest.
    var isPale: Bool {
        let r = Double((hex >> 16) & 0xFF), g = Double((hex >> 8) & 0xFF), b = Double(hex & 0xFF)
        return (0.299 * r + 0.587 * g + 0.114 * b) / 255 > 0.68
    }
}

/// What stands for a charge: the service's own mark when it's a known one,
/// otherwise the tile of its category or bucket.
struct ServiceMark: View {
    let label: String
    var emoji: String? = nil
    var symbol: String = "repeat"
    var tint: Color? = nil
    var size: CGFloat = 44

    var body: some View {
        if let brand = Brand.match(label) {
            let shape = RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
            shape
                .fill(Color(UIColor(hex: brand.hex)))
                .overlay {
                    Image("Brands/\(brand.asset)")
                        .resizable()
                        .scaledToFit()
                        .foregroundStyle(brand.isPale ? Color.black : .white)
                        .frame(width: size * 0.56, height: size * 0.56)
                }
                .overlay(shape.strokeBorder(Palette.hairline, lineWidth: 1))
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        } else {
            // Opaque behind the tint: tiles overlap on a calendar day.
            CategoryTile(emoji: emoji, symbol: symbol, size: size, tint: tint, symbolColor: tint)
                .background(RoundedRectangle(cornerRadius: size * 0.3, style: .continuous).fill(Palette.surface))
        }
    }
}
