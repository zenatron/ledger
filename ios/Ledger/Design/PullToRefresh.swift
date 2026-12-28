import SwiftUI

/// Whether a finger is on the page. Not observed: nothing redraws for it.
final class ScrollTouch {
    fileprivate(set) var down = false

    /// Returns once the page has been let go of.
    func released() async {
        while down, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(40)) }
    }
}

extension View {
    /// Pull to refresh that never ends under a finger. A quick answer used to
    /// end it mid-pull, which left the spinner running off screen and the bar
    /// above jumping about.
    func pullToRefresh(_ load: @escaping (ScrollTouch) async -> Void) -> some View {
        modifier(PullToRefresh(load: load))
    }
}

private struct PullToRefresh: ViewModifier {
    let load: (ScrollTouch) async -> Void
    @State private var touch = ScrollTouch()

    func body(content: Content) -> some View {
        content
            .onScrollPhaseChange { _, phase in touch.down = phase == .interacting || phase == .tracking }
            .refreshable {
                await load(touch)
                await touch.released()
            }
    }
}
