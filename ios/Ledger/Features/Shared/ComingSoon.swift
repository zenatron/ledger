import SwiftUI

/// A tab that exists on the web and arrives in a later TestFlight build.
struct ComingSoon: View {
    let title: String
    let symbol: String
    let text: String

    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                CategoryTile(emoji: nil, symbol: symbol, size: 64)
                Text("In the next build")
                    .font(Typeface.display(24))
                    .foregroundStyle(Palette.ink)
                Text(text)
                    .font(Typeface.body(16))
                    .foregroundStyle(Palette.ink3)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 300)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .paperBackground()
            .navigationTitle(title)
        }
    }
}
