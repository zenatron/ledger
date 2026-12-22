import SwiftUI
import UIKit

/// The "paper statement" palette, converted from the web app's OKLCH tokens in
/// `src/routes/layout.css`. Light is warm cream paper with espresso ink; dark
/// inverts to espresso paper with lightened ink. Ink *lightens* as it gets less
/// important. Keep this in step with layout.css: a second palette is a second app.
enum Palette {
    static let paper = dynamic(0xF7F3EA, 0x15110C)
    static let surface = dynamic(0xFEFDFA, 0x1F1B14)
    static let surface2 = dynamic(0xEFEBE2, 0x2C271F)
    static let surfaceHi = dynamic(0xE7E2D9, 0x37322A)
    static let hairline = dynamic(0x30271F, 0xECE3D6, lightAlpha: 0.16, darkAlpha: 0.13)
    static let hairlineStrong = dynamic(0x30271F, 0xECE3D6, lightAlpha: 0.30, darkAlpha: 0.26)

    static let ink = dynamic(0x281E16, 0xF2EEE7)
    static let ink2 = dynamic(0x50453C, 0xC4C0B9)
    static let ink3 = dynamic(0x706760, 0x99958D)
    static let ink4 = dynamic(0x8E8882, 0x75716A)

    // Semantic colours are reserved for state.
    static let approve = dynamic(0x007F35, 0x53BE70)
    static let deny = dynamic(0xC51E21, 0xF75E54)
    static let pending = dynamic(0x9F5700, 0xE4A249)
    static let seal = dynamic(0x7D3AB7, 0xB97DF7)
    static let info = dynamic(0x006AC0, 0x4BA3F7)

    /// `nonisolated`, closure included: SwiftUI resolves dynamic colours on its
    /// render thread mid-animation, and the module's main-actor default made
    /// that a runtime isolation trap (a crash on opening a sheet or a menu).
    nonisolated static func dynamic(
        _ light: UInt32, _ dark: UInt32, lightAlpha: CGFloat = 1, darkAlpha: CGFloat = 1
    ) -> Color {
        Color(UIColor { @Sendable traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(hex: dark, alpha: darkAlpha)
                : UIColor(hex: light, alpha: lightAlpha)
        })
    }

    /// A workspace accent. The stored hex is tuned for paper; on espresso it is
    /// lifted 18% toward white, as the web app does, so it stays legible.
    nonisolated static func accent(hex: String) -> Color {
        let base = UIColor(hexString: hex) ?? UIColor(hex: 0xC9700A)
        return Color(UIColor { @Sendable traits in
            traits.userInterfaceStyle == .dark ? base.mixed(with: .white, amount: 0.18) : base
        })
    }
}

nonisolated extension UIColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: alpha)
    }

    convenience init?(hexString: String) {
        var s = hexString.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        self.init(hex: v)
    }

    func mixed(with other: UIColor, amount: CGFloat) -> UIColor {
        var (r1, g1, b1, a1): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        var (r2, g2, b2, a2): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        other.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        let t = amount
        return UIColor(
            red: r1 + (r2 - r1) * t, green: g1 + (g2 - g1) * t, blue: b1 + (b2 - b1) * t, alpha: a1)
    }
}

/// The workspace accent, injected at the root so every view can tint with it.
private struct AccentKey: EnvironmentKey {
    static let defaultValue: Color = Palette.accent(hex: "#C9700A")
}

extension EnvironmentValues {
    var ledgerAccent: Color {
        get { self[AccentKey.self] }
        set { self[AccentKey.self] = newValue }
    }
}
