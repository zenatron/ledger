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
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Overline(text: overline)
                Spacer()
                Button {
                    // Opening the arithmetic is asking to see the figures.
                    if expanded {
                        withAnimation(.snappy(duration: 0.24)) { expanded = false }
                    } else {
                        reveal { withAnimation(.snappy(duration: 0.24)) { expanded = true } }
                    }
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Palette.ink3)
                        .rotationEffect(.degrees(expanded ? 180 : 0))
                        .frame(width: 32, height: 24)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(expanded ? "Hide the breakdown" : "Show the breakdown")
            }

            Button {
                Haptics.tap()
                if revealed {
                    withAnimation(.easeOut(duration: 0.18)) { revealed = false }
                } else {
                    reveal {}
                }
            } label: {
                Group {
                    if let sts {
                        Text(revealed ? Format.money(sts.freeMinor, sts.currency) : masked(sts.currency))
                            .contentTransition(.numericText())
                    } else {
                        Text(masked("USD")).redacted(reason: .placeholder)
                    }
                }
                .font(Typeface.display(44))
                .monospacedDigit()
                .foregroundStyle(sts?.status == .over ? Palette.deny : Palette.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(revealed ? "Safe to spend, \(sts.map { Format.money($0.freeMinor, $0.currency) } ?? "")" : "Safe to spend, hidden. Double-tap to reveal.")

            if let sts {
                if revealed {
                    Label {
                        Text(sts.summary)
                    } icon: {
                        Image(systemName: "sparkles")
                    }
                    .font(Typeface.body(16))
                    .foregroundStyle(accent)
                    .transition(.opacity)
                }
                Text(footnote(sts))
                    .font(Typeface.body(15))
                    .foregroundStyle(Palette.ink3)
                    .monospacedDigit()

                if expanded {
                    breakdown(sts)
                        .padding(.top, 6)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
        }
        .padding(20)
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

    private func footnote(_ s: SafeToSpend) -> String {
        let b = s.breakdown
        let m = { Format.money($0, s.currency) }
        return "\(m(b.upcomingBillsMinor)) bills · \(m(b.savingsMinor)) saved · \(m(b.cashCommittedMinor)) approved this month"
    }

    @ViewBuilder
    private func breakdown(_ s: SafeToSpend) -> some View {
        let b = s.breakdown
        VStack(spacing: 0) {
            line("Income this month", b.incomeMinor, s.currency, sign: "")
            line("Spent", b.cashSpentMinor, s.currency, sign: "−")
            line("Approved, not yet bought", b.cashCommittedMinor, s.currency, sign: "−")
            line(b.upcomingBillsEstimated ? "Bills still due (some estimated)" : "Bills still due", b.upcomingBillsMinor, s.currency, sign: "−")
            line("Set aside in buckets", b.savingsMinor, s.currency, sign: "−")
            Rule(strong: true).padding(.vertical, 4)
            line("Free to spend", s.freeMinor, s.currency, sign: "", bold: true)
            if b.reservedMinor > 0 {
                line("If every pending request is approved", s.afterReservedMinor, s.currency, sign: "", muted: true)
            }
            if let onPlan = s.onPlanMinor, b.budgetRemainingMinor != nil {
                line("Within your budget", onPlan, s.currency, sign: "", muted: true)
            }
        }
    }

    private func line(_ label: String, _ minor: Int, _ currency: String, sign: String, bold: Bool = false, muted: Bool = false) -> some View {
        HStack {
            Text(label)
            Spacer()
            Text("\(minor == 0 ? "" : sign)\(Format.money(minor, currency))")
                .monospacedDigit()
        }
        .font(Typeface.body(15, bold ? .semibold : .regular))
        .foregroundStyle(muted ? Palette.ink3 : Palette.ink2)
        .padding(.vertical, 6)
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
