import SwiftUI
import UIKit

/// Type is the identity. Body and UI are Hanken Grotesk; mastheads and every
/// hero number are Atkinson Hyperlegible, chosen because its 0/O and 1/l/I stay
/// distinct at a glance — misreading a money figure is the worst outcome here.
/// System chrome (tab bar, alerts, keyboards) stays San Francisco, as on iOS.
///
/// Every size scales with Dynamic Type relative to a text style.
enum Typeface {
    static let bodyName = "HankenGrotesk-Regular"
    static let displayRegular = "AtkinsonHyperlegible-Regular"
    static let displayBold = "AtkinsonHyperlegible-Bold"

    static func body(_ size: CGFloat, _ weight: Font.Weight = .regular, relativeTo style: Font.TextStyle = .body) -> Font {
        .custom(bodyName, size: size, relativeTo: style).weight(weight)
    }

    static func display(_ size: CGFloat, bold: Bool = true, relativeTo style: Font.TextStyle = .largeTitle) -> Font {
        .custom(bold ? displayBold : displayRegular, size: size, relativeTo: style)
    }

    /// Navigation bar titles in the display face, so the large "Ledger" title
    /// collapses natively but still reads as the web app's masthead.
    static func configureNavigationBars() {
        let ink = UIColor(Palette.ink)
        let large = UIFontMetrics(forTextStyle: .largeTitle)
            .scaledFont(for: UIFont(name: displayBold, size: 38) ?? .preferredFont(forTextStyle: .largeTitle))
        let inline = UIFontMetrics(forTextStyle: .headline)
            .scaledFont(for: UIFont(name: displayBold, size: 18) ?? .preferredFont(forTextStyle: .headline))
        let appearance = UINavigationBarAppearance()
        appearance.configureWithTransparentBackground()
        appearance.largeTitleTextAttributes = [.font: large, .foregroundColor: ink]
        appearance.titleTextAttributes = [.font: inline, .foregroundColor: ink]
        UINavigationBar.appearance().standardAppearance = appearance
        UINavigationBar.appearance().scrollEdgeAppearance = appearance
        UINavigationBar.appearance().compactAppearance = appearance
    }
}
