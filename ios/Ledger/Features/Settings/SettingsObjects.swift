import SwiftUI
import UIKit

// The physical things Settings is made of. The pictures come from
// scripts/render/settings.py; the paper is drawn here.

/// One of the rendered things, at a size. Never read aloud: the words beside it do.
struct Miniature: View {
    let name: String
    var size: CGFloat = 40

    var body: some View {
        Image("set-\(name)")
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// The household's name engraved in a brass plate. The screws stay their size;
/// only the metal between them stretches.
struct Nameplate: View {
    let name: String

    private static let plate: UIImage? = UIImage(named: "set-plate")?.cgImage
        .map { UIImage(cgImage: $0, scale: 3, orientation: .up) }

    var body: some View {
        Text(name)
            .font(Typeface.display(26, relativeTo: .title2))
            .foregroundStyle(Color(red: 0.19, green: 0.12, blue: 0.03))
            // Cut into the metal: a lit lower lip.
            .shadow(color: .white.opacity(0.45), radius: 0, y: 1)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 52)
            .padding(.vertical, 28)
            .frame(maxWidth: .infinity, minHeight: 104)
            .background {
                if let plate = Self.plate {
                    let art = Image(uiImage: plate)
                        .resizable(capInsets: EdgeInsets(top: 40, leading: 52, bottom: 40, trailing: 52))
                    art.overlay {
                        LinearGradient(colors: [.white.opacity(0.28), .clear, .black.opacity(0.14), .white.opacity(0.08)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing)
                            .mask(art)
                    }
                    .accessibilityHidden(true)
                }
            }
            .accessibilityAddTraits(.isHeader)
    }
}

/// Ink on paper that stays paper in the dark: tickets and tags.
enum Stock {
    static let manila = Palette.dynamic(0xF0DBAE, 0xD8BC86)
    static let ink = Color(red: 0.16, green: 0.11, blue: 0.06)
    static let faint = Color(red: 0.36, green: 0.27, blue: 0.16)
}
