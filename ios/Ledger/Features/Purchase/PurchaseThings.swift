import SwiftUI

/// A photo as a print held to the page by a paperclip. The content fills the
/// picture; the white border and the clip are the print's.
struct Print<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        content
            .clipShape(RoundedRectangle(cornerRadius: 3))
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 5).fill(Palette.dynamic(0xFFFFFF, 0xE6E0D4))
                .shadow(color: .black.opacity(0.18), radius: 8, y: 4))
            .overlay(alignment: .topLeading) {
                Image("paperclip")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 34, height: 68)
                    .rotationEffect(.degrees(-9))
                    .shadow(color: .black.opacity(0.25), radius: 1.5, x: 1, y: 2)
                    .offset(x: 20, y: -18)
                    .accessibilityHidden(true)
                    .allowsHitTesting(false)
            }
            .rotationEffect(.degrees(-0.9))
            .padding(.top, 14) // room for the clip
    }
}

/// How much of a hold has gone by, to the nearest rendered level of sand.
struct Hourglass: View {
    let passed: Double

    var body: some View {
        // Full and empty are kept for the two ends: a minute in isn't "not started" forever.
        let level = passed >= 1 ? 100 : min(75, max(0, Int((passed * 4).rounded()) * 25))
        Image("hourglass-\(level)")
            .resizable()
            .scaledToFit()
            .frame(width: 196, height: 196)
            .accessibilityHidden(true)
    }

    /// From when it was put to sleep (not the last "wait more") to when it wakes.
    static func passed(history: [PurchaseDetail.Event], until: Date, now: Date = .now) -> Double {
        var since: Date?
        for e in history.sorted(by: { $0.at > $1.at }) {
            guard e.toState == .held else { break }
            since = e.at
        }
        guard let since, until > since else { return until <= now ? 1 : 0 }
        return min(1, max(0, now.timeIntervalSince(since) / until.timeIntervalSince(since)))
    }
}
