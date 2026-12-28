import SwiftUI
import UIKit

/// A service recognised by its name in a charge. Matched on the phone against
/// bundled sets, so no one else learns what a household pays for.
nonisolated protocol NamedService: Sendable {
    var name: String { get }
    /// An everyday word ("Medium", "Target"): only a match when it's the whole name.
    var whole: Bool { get }
    /// Longest name first, so "youtube music" wins over "youtube".
    static var all: [Self] { get }
}

nonisolated extension NamedService {
    /// "Netflix (family plan)" → Netflix; "Notional" → nothing.
    static func matches(_ label: String) -> [Self] {
        let words = label.lowercased()
            .split { !$0.isLetter && !$0.isNumber }
            .joined(separator: " ")
        return all.filter { $0.whole ? words == $0.name : " \(words) ".contains(" \($0.name) ") }
    }
}

/// A service's current app icon. The artwork is fetched on the Mac before a
/// build (scripts/fetch-app-icons.ts) and isn't in the repository, so a build
/// without it finds no image here and falls back to `Brand`.
nonisolated struct AppIcon: NamedService {
    let name: String
    let asset: String
    let whole: Bool

    static func image(for label: String) -> UIImage? {
        matches(label).lazy.compactMap { UIImage(named: "AppIcons/\($0.asset)") }.first
    }
}

/// A service's glyph and colour from Simple Icons, committed with the app.
nonisolated struct Brand: NamedService {
    let name: String
    let asset: String
    let hex: UInt32
    let whole: Bool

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

    private enum Mark { case icon(UIImage), glyph(Brand), none }

    /// Rows ask on every pass while scrolling, and a name's answer never changes.
    private static var marks: [String: Mark] = [:]

    private static func mark(for label: String) -> Mark {
        if let hit = marks[label] { return hit }
        let mark: Mark = AppIcon.image(for: label).map { .icon($0) }
            ?? Brand.matches(label).first.map { .glyph($0) } ?? .none
        marks[label] = mark
        return mark
    }

    /// The first of these names that has a mark (the shop, then the item), or the last.
    static func known(_ names: String?...) -> String {
        let names = names.compactMap { $0 }
        return names.first { if case .none = mark(for: $0) { false } else { true } } ?? names.last ?? ""
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
        switch Self.mark(for: label) {
        case .icon(let icon):
            Image(uiImage: icon)
                .resizable()
                .scaledToFill()
                .frame(width: size, height: size)
                .clipShape(shape)
                .overlay(shape.strokeBorder(Palette.hairline, lineWidth: 1))
                .accessibilityHidden(true)
        case .glyph(let brand):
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
        case .none:
            // Opaque behind the tint: tiles overlap on a calendar day.
            CategoryTile(emoji: emoji, symbol: symbol, size: size, tint: tint, symbolColor: tint)
                .background(RoundedRectangle(cornerRadius: size * 0.3, style: .continuous).fill(Palette.surface))
        }
    }
}
