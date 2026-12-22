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
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 8) {
                // The figure: tap to reveal it, then tap again for the arithmetic.
                Button {
                    Haptics.tap()
                    if !revealed { reveal {} } else { withAnimation(.snappy(duration: 0.24)) { expanded.toggle() } }
                } label: {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 6) {
                            Overline(text: overline)
                            Group {
                                if let sts {
                                    Text(revealed ? Format.money(sts.freeMinor, sts.currency) : masked(sts.currency))
                                        .contentTransition(.numericText())
                                        // Neutral under the mask: red would answer as loudly as the digits.
                                        .foregroundStyle(!revealed ? Palette.ink3 : sts.freeMinor < 0 ? Palette.deny : Palette.ink)
                                } else {
                                    Text(masked("USD")).redacted(reason: .placeholder).foregroundStyle(Palette.ink3)
                                }
                            }
                            .font(Typeface.display(36))
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                        }
                        Spacer(minLength: 4)
                        if revealed {
                            Image(systemName: "chevron.down")
                                .font(.system(size: 16, weight: .medium))
                                .foregroundStyle(Palette.ink3)
                                .rotationEffect(.degrees(expanded ? 180 : 0))
                                .padding(.top, 2)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(!revealed ? "Safe to spend, hidden. Double-tap to reveal."
                    : "Safe to spend, \(sts.map { Format.money($0.freeMinor, $0.currency) } ?? "")")
                .accessibilityHint(revealed ? (expanded ? "Hides the breakdown" : "Shows how this is calculated") : "")

                // The banking-app eye: reveal for as long as you're looking, no longer.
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
                        .foregroundStyle(Palette.ink3)
                        .frame(width: 32, height: 28)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(revealed ? "Hide the amount" : "Reveal the amount")
            }

            if let sts {
                if !revealed {
                    Text("Hidden. Tap to reveal.")
                        .font(Typeface.body(14))
                        .foregroundStyle(Palette.ink3)
                        .padding(.top, 8)
                } else {
                    // Harmony's read, in the tone of the answer; the mark says who is speaking.
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: "sparkles").font(.system(size: 12)).foregroundStyle(accent)
                        Text(sts.summary)
                    }
                    .font(Typeface.body(14))
                    .foregroundStyle(toneColor(sts))
                    .padding(.top, 8)
                    .transition(.opacity)
                }

                if expanded && revealed {
                    breakdown(sts)
                        .padding(.top, 14)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                } else {
                    Text(footnote(sts))
                        .font(Typeface.body(14))
                        .foregroundStyle(Palette.ink3)
                        .monospacedDigit()
                        .padding(.top, 8)
                    if sts.breakdown.sleepingMinor > 0 {
                        Label("\(amount(sts.breakdown.sleepingMinor, sts.currency)) sleeping on it", systemImage: "moon")
                            .font(Typeface.body(14))
                            .foregroundStyle(Palette.seal)
                            .padding(.top, 4)
                    }
                }
            }
        }
        .padding(18)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Palette.surface)
                .shadow(color: Palette.ink.opacity(0.06), radius: 14, y: 6)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Palette.hairline, lineWidth: 1)
        )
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

    private func masked(_ currency: String) -> String {
        let symbol = Format.money(0, currency).filter { !$0.isNumber && $0 != "." && $0 != "," }
        return "\(symbol)••••"
    }

    /// A figure, or its mask: "$••••" keeps the shape without the digits.
    private func amount(_ minor: Int, _ currency: String) -> String {
        revealed ? Format.money(minor, currency) : masked(currency)
    }

    private func footnote(_ s: SafeToSpend) -> String {
        let b = s.breakdown
        let approved = b.cashCommittedMinor > 0 ? " · \(amount(b.cashCommittedMinor, s.currency)) approved" : ""
        return "\(amount(b.upcomingBillsMinor, s.currency)) bills · \(amount(b.savingsMinor, s.currency)) saved\(approved) this month"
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
            Rule().padding(.bottom, 6)
            line("Income", b.incomeMinor, s.currency, kind: .add)
            line("Recurring", b.upcomingBillsMinor, s.currency, kind: .sub, estimate: b.upcomingBillsEstimated)
            line("Saved", b.savingsMinor, s.currency, kind: .sub)
            line("Approved", b.cashCommittedMinor, s.currency, kind: .sub)
            line("Spent", b.cashSpentMinor, s.currency, kind: .sub)
            Rule().padding(.vertical, 6)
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
