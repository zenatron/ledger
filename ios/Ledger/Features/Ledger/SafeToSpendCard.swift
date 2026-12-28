import LocalAuthentication
import SwiftUI

/// Harmony's number: what is free to spend for the rest of the month.
/// Masked by default because it is legible from across a room; tap to reveal,
/// tap the chevron to see the arithmetic line by line.
struct SafeToSpendCard: View {
    let sts: SafeToSpend?
    @Environment(\.ledgerAccent) private var accent
    @State private var revealed = false
    @State private var expanded = false
    @AppStorage(Biometrics.settingKey) private var requireAuth = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        VStack(spacing: 0) {
            till.zIndex(1)
            tape.padding(.horizontal, 12).padding(.top, -10)
        }
        // Behind Face ID, the figure doesn't outlive leaving the app.
        .onChange(of: scenePhase) { _, phase in
            if phase == .background && requireAuth { revealed = false; expanded = false }
        }
        .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 20, style: .continuous))
        .contextMenu {
            Button {
                if revealed { withAnimation(.easeOut(duration: 0.18)) { revealed = false } } else { reveal {} }
            } label: {
                Label(revealed ? "Hide the figure" : "Show the figure", systemImage: revealed ? "eye.slash" : "eye")
            }
            Button {
                if expanded {
                    withAnimation(.snappy(duration: 0.24)) { expanded = false }
                } else {
                    reveal { withAnimation(.snappy(duration: 0.24)) { expanded = true } }
                }
            } label: {
                Label(expanded ? "Hide the breakdown" : "Show the breakdown", systemImage: "list.bullet.rectangle")
            }
            if let sts {
                Button {
                    UIPasteboard.general.string = Format.money(sts.freeMinor, sts.currency)
                    Haptics.tap()
                } label: { Label("Copy amount", systemImage: "doc.on.doc") }
            }
        }
    }

    /// The counter itself: a walnut case with the figure in its window.
    private var till: some View {
        // The figure: tap to reveal it, then tap again for the arithmetic.
        Button {
            Haptics.tap()
            if !revealed { reveal {} } else { withAnimation(.snappy(duration: 0.24)) { expanded.toggle() } }
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Overline(text: overline, color: Self.engraved)
                        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                        .fixedSize(horizontal: false, vertical: true)
                    if revealed {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(Self.engraved)
                            .rotationEffect(.degrees(expanded ? 180 : 0))
                    }
                    Spacer(minLength: 0)
                }
                .padding(.trailing, 36) // the eye's corner
                .frame(minHeight: 24)
                TillCounter(
                    figure: revealed ? sts.map { Format.money($0.freeMinor, $0.currency) } : nil,
                    symbol: symbol(sts?.currency ?? "USD"), negative: (sts?.freeMinor ?? 0) < 0)
            }
            .padding(14)
            .contentShape(Rectangle())
        }
        // Not .plain, which fades what's pressed and lets you see behind the shutters.
        .buttonStyle(SolidPressStyle())
        .accessibilityLabel(!revealed ? "Safe to spend, hidden. Double-tap to reveal."
            : "Safe to spend, \(sts.map { Format.money($0.freeMinor, $0.currency) } ?? "")")
        .accessibilityHint(revealed ? (expanded ? "Hides the breakdown" : "Shows how this is calculated") : "")
        // The banking-app eye: reveal for as long as you're looking, no longer.
        .overlay(alignment: .topTrailing) {
            Button {
                Haptics.tap()
                if revealed {
                    withAnimation(.easeOut(duration: 0.18)) { revealed = false; expanded = false }
                } else {
                    reveal {}
                }
            } label: {
                Image(systemName: revealed ? "eye.slash" : "eye")
                    .font(.system(size: 17))
                    .foregroundStyle(Self.engraved)
                    .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(revealed ? "Hide the amount" : "Reveal the amount")
            .padding(.top, 4)
            .padding(.trailing, 6)
        }
        .background {
            Walnut()
                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(
            LinearGradient(colors: [.white.opacity(0.35), .white.opacity(0.04), .black.opacity(0.35)], startPoint: .top, endPoint: .bottom),
            lineWidth: 1.5))
        .shadow(color: .black.opacity(0.22), radius: 9, y: 5)
    }

    private static let engraved = Color(red: 0.97, green: 0.90, blue: 0.76)

    /// The slip the till feeds out: Harmony's read, and the sum line by line.
    private var tape: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let sts {
                if !revealed {
                    Text("Hidden. Tap to reveal.")
                        .font(Typeface.body(14))
                        .foregroundStyle(Palette.ink3)
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                        .onTapGesture { Haptics.tap(); reveal {} }
                } else {
                    // Harmony's read, in the tone of the answer; the mark says who is speaking.
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        HarmonyFace(size: 20).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 5 }
                        Text(sts.summary)
                    }
                    .font(Typeface.body(14))
                    .foregroundStyle(toneColor(sts))
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity)

                    if expanded {
                        breakdown(sts)
                            .padding(.top, 12)
                            .transition(.opacity)
                    } else {
                        Text(footnote(sts))
                            .font(Typeface.body(13))
                            .fixedSize(horizontal: false, vertical: true)
                            .foregroundStyle(Palette.ink3)
                            .monospacedDigit()
                            .padding(.top, 6)
                        if sts.breakdown.sleepingMinor > 0 {
                            Label("\(Format.money(sts.breakdown.sleepingMinor, sts.currency)) sleeping on it", systemImage: "moon")
                                .font(Typeface.body(13))
                                .foregroundStyle(Palette.seal)
                                .padding(.top, 4)
                        }
                    }
                }
            } else {
                Text(" ").font(Typeface.body(14))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.top, 19)
        .padding(.bottom, 16)
        .background(SlipShape(tooth: 6).fill(Palette.surface).shadow(color: .black.opacity(0.1), radius: 5, y: 3))
    }

    /// Show the figure, asking for Face ID first when Settings says to.
    private func reveal(then: @escaping () -> Void) {
        guard requireAuth, !revealed else {
            withAnimation(.easeOut(duration: 0.18)) { revealed = true }
            then()
            return
        }
        Task {
            guard await Biometrics.authenticate(reason: "Show what's safe to spend") else { return }
            withAnimation(.easeOut(duration: 0.18)) { revealed = true }
            then()
        }
    }

    private var overline: String {
        guard let sts else { return "Safe to spend" }
        var end = Calendar.current.date(from: sts.horizon.toExclusive.dateComponents) ?? .now
        end = Calendar.current.date(byAdding: .day, value: -1, to: end) ?? end
        return "Safe to spend · through \(end.formatted(.dateTime.month(.abbreviated).day()))"
    }

    private func symbol(_ currency: String) -> String {
        Format.money(0, currency).filter { !$0.isNumber && $0 != "." && $0 != "," && !$0.isWhitespace }
    }

    private func footnote(_ s: SafeToSpend) -> String {
        let b = s.breakdown
        let approved = b.cashCommittedMinor > 0 ? " · \(Format.money(b.cashCommittedMinor, s.currency)) approved" : ""
        return "\(Format.money(b.upcomingBillsMinor, s.currency)) bills · \(Format.money(b.savingsMinor, s.currency)) saved\(approved) this month"
    }

    private func toneColor(_ s: SafeToSpend) -> Color {
        switch s.status {
        case .over: Palette.deny
        case .tight: Palette.pending
        case .clear: Palette.ink3
        }
    }

    /// The runway: how income becomes the free number, line by line (the web's order).
    @ViewBuilder
    private func breakdown(_ s: SafeToSpend) -> some View {
        let b = s.breakdown
        VStack(spacing: 0) {
            SlipRule().padding(.bottom, 6)
            line("Income", b.incomeMinor, s.currency, kind: .add)
            line("Recurring", b.upcomingBillsMinor, s.currency, kind: .sub, estimate: b.upcomingBillsEstimated)
            line("Saved", b.savingsMinor, s.currency, kind: .sub)
            line("Approved", b.cashCommittedMinor, s.currency, kind: .sub)
            line("Spent", b.cashSpentMinor, s.currency, kind: .sub)
            SlipRule().padding(.vertical, 6)
            line("Free to spend", s.freeMinor, s.currency, kind: .total)
            if b.reservedMinor > 0 {
                plain("Reserved for pending", "−" + Format.money(b.reservedMinor, s.currency), Palette.pending).padding(.top, 6)
                plain("If all approved", Format.money(s.afterReservedMinor, s.currency),
                      s.afterReservedMinor < 0 ? Palette.pending : Palette.ink2)
            }
            if b.sleepingMinor > 0 {
                HStack {
                    Label("Sleeping", systemImage: "moon")
                    Spacer()
                    Text(Format.money(b.sleepingMinor, s.currency)).monospacedDigit()
                }
                .font(Typeface.body(15))
                .foregroundStyle(Palette.seal)
                .padding(.vertical, 3)
            }
            if let left = b.budgetRemainingMinor {
                plain(b.budgetRemainingKind == "categories" ? "Left across budgets" : "Left in your budget",
                      Format.money(left, s.currency), left < 0 ? Palette.pending : Palette.ink2)
            }
            if b.upcomingBillsEstimated {
                Text("The dotted figure is an estimate. Some bills ask you to confirm the final amount.")
                    .font(Typeface.body(12))
                    .foregroundStyle(Palette.ink3)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 8)
            }
        }
    }

    private enum LineKind { case add, sub, total }

    private func line(_ label: String, _ minor: Int, _ currency: String, kind: LineKind, estimate: Bool = false) -> some View {
        // A sign belongs to a movement, not to a zero: "−$0.00" reads as a debt of nothing.
        let sign = minor == 0 ? "" : kind == .add ? "+" : kind == .sub ? "−" : ""
        let color: Color = switch kind {
        case .total: minor < 0 ? Palette.deny : Palette.ink
        case .add: minor > 0 ? Palette.approve : Palette.ink
        case .sub: Palette.ink3
        }
        return HStack {
            Text(label).foregroundStyle(kind == .total ? Palette.ink : Palette.ink3)
            Spacer()
            Text(sign + Format.money(kind == .total ? minor : abs(minor), currency))
                .monospacedDigit()
                .fontWeight(kind == .total ? .semibold : .regular)
                .foregroundStyle(color)
                .underline(estimate, pattern: .dot, color: Palette.ink3)
        }
        .font(Typeface.body(15))
        .padding(.vertical, 3)
    }

    private func plain(_ label: String, _ value: String, _ color: Color) -> some View {
        HStack {
            Text(label).foregroundStyle(Palette.ink3)
            Spacer()
            Text(value).monospacedDigit().foregroundStyle(color)
        }
        .font(Typeface.body(15))
        .padding(.vertical, 3)
    }
}

/// Pressed, it darkens a touch and stays solid.
private struct SolidPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .compositingGroup()
            .brightness(configuration.isPressed ? -0.05 : 0)
    }
}

/// Face ID (or Touch ID, or the passcode) in front of the Safe to Spend figure.
enum Biometrics {
    static let settingKey = "revealWithBiometrics"

    /// "Face ID", "Touch ID", or "Passcode" — what this phone will ask for.
    static var name: String {
        let ctx = LAContext()
        _ = ctx.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        switch ctx.biometryType {
        case .faceID: return "Face ID"
        case .touchID: return "Touch ID"
        case .opticID: return "Optic ID"
        default: return "Passcode"
        }
    }

    static var available: Bool {
        LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil)
    }

    static func authenticate(reason: String) async -> Bool {
        do {
            return try await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
        } catch {
            return false
        }
    }
}
