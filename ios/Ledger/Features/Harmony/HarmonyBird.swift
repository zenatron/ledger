import SwiftUI

/// Harmony is a magpie: a songbird that keeps shiny things. Rendered poses
/// (`scripts/render/harmony.py`), changed like a figure on a desk that moves
/// when you look away. It never asks for anything.
struct HarmonyBird: View {
    enum Mood { case idle, thinking, found, asleep }
    var mood = Mood.idle

    @Environment(\.accessibilityReduceMotion) private var still
    @State private var pose = "idle"

    var body: some View {
        Image("harmony-\(pose)")
            .resizable()
            .scaledToFit()
            .id(pose)
            .transition(.opacity)
            .accessibilityHidden(true)
            .task(id: mood) { await live() }
    }

    private func live() async {
        switch mood {
        case .asleep:
            show("sleep")
        case .found:
            show("found")
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { await rest() }
        case .thinking:
            show("think")
            while !still, !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(1100))
                if Task.isCancelled { return }
                show(pose == "think" ? "think2" : "think")
            }
        case .idle:
            await rest()
        }
    }

    /// Standing about, with a blink now and then.
    private func rest() async {
        show("idle")
        while !still, !Task.isCancelled {
            try? await Task.sleep(for: .seconds(Double.random(in: 2.5...6)))
            if Task.isCancelled { return }
            pose = "blink"
            try? await Task.sleep(for: .milliseconds(130))
            if Task.isCancelled { return }
            pose = "idle"
        }
    }

    private func show(_ next: String) {
        withAnimation(still ? nil : .easeInOut(duration: 0.16)) { pose = next }
    }
}

/// Head and shoulders, wherever Harmony signs what it says.
struct HarmonyFace: View {
    var size: CGFloat = 24

    var body: some View {
        Image("harmony-face")
            .resizable()
            .scaledToFill()
            .frame(width: size, height: size)
            .clipShape(Circle())
            .accessibilityHidden(true)
    }
}
