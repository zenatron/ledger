import SwiftUI

/// The purchase page's actions that need a word or a figure first: marking it
/// as bought, recording a refund, asking again after a denial, or allowing it
/// after all. A half-height sheet over the purchase, so it stays in view; the
/// server's own wording comes back here if it refuses.
struct PurchaseForm: View {
    enum Kind: String, Identifiable {
        case complete, refund, appeal, override
        var id: String { rawValue }

        var action: String {
            switch self {
            case .complete: "complete"
            case .refund: "refund"
            case .appeal: "appeal"
            case .override: "overrideDenial"
            }
        }
    }

    let kind: Kind
    let detail: PurchaseDetail
    let me: Me
    let submit: ([String: String]) async throws -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.ledgerAccent) private var accent
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var amount = ""
    @State private var date = Date.now
    @State private var note = ""
    @State private var busy = false
    @State private var errorText: String?
    @FocusState private var amountFocused: Bool
    @FocusState private var noteFocused: Bool

    private var currency: String { detail.item.currency }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 0) {
                    switch kind {
                    case .complete: till
                    case .refund: returned
                    case .appeal, .override: answer
                    }

                    Text(hint)
                        .font(Typeface.body(14))
                        .foregroundStyle(Palette.ink3)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 16)

                    if let errorText {
                        Text(errorText)
                            .font(Typeface.body(15))
                            .foregroundStyle(Palette.deny)
                            .multilineTextAlignment(.center)
                            .padding(.top, 12)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 20)
                .padding(.top, 4)
            }
            .paperBackground()
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(confirm) { Task { await send() } }
                        .buttonStyle(.glassProminent)
                        .tint(kind == .override ? Palette.approve : accent)
                        .disabled(busy || !ready)
                }
            }
            .onAppear {
                if kind == .complete {
                    amount = MoneyField.decimal(detail.approvedAmountMinor ?? detail.requestedAmountMinor, currency)
                }
                if kind == .appeal || kind == .override { noteFocused = true } else { amountFocused = true }
            }
            .sensoryFeedback(.error, trigger: errorText) { _, new in new != nil }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(busy)
    }

    private var name: String { detail.item.itemName }
    /// What was paid, or before that what was agreed.
    private var agreed: Int { detail.approvedAmountMinor ?? detail.requestedAmountMinor }
    private var paid: Int { detail.finalAmountMinor ?? detail.requestedAmountMinor }

    // MARK: the paper

    /// Marking it as bought: the till slip, waiting for the figure.
    private var till: some View {
        slip {
            header
            SlipRule().padding(.vertical, 12)
            Overline(text: "You paid")
            MoneyField(amount: $amount, currency: currency, focus: $amountFocused)
                .padding(.top, 4)
            if MoneyField.isPositive(amount) {
                Text(against)
                    .font(Typeface.body(14))
                    .multilineTextAlignment(.center)
                    .monospacedDigit()
                    .foregroundStyle(MoneyField.minor(amount, currency) > agreed ? Palette.pending : Palette.ink3)
            }
            SlipRule().padding(.top, 12)
            // Its own line at the largest text, rather than a label broken in two.
            let large = typeSize.isAccessibilitySize
            let layout = large ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout())
            layout {
                Text("Bought on").foregroundStyle(Palette.ink3).accessibilityHidden(true)
                if !large { Spacer() }
                DatePicker("Bought on", selection: $date, in: ...Date.now, displayedComponents: .date)
                    .labelsHidden()
                    .tint(accent)
            }
            .font(Typeface.body(17))
            .padding(.top, 8)
        }
    }

    /// How the figure typed sits against the one agreed.
    private var against: String {
        let over = MoneyField.minor(amount, currency) - agreed
        let said = detail.approvedAmountMinor == nil ? "asked" : "approved"
        if over == 0 { return "As \(said)" }
        return "\(Format.money(abs(over), currency)) \(over > 0 ? "over" : "under") what was \(said)"
    }

    /// A refund: a return slip laid over the foot of the original receipt.
    private var returned: some View {
        VStack(spacing: -14) {
            slip(quiet: true) {
                header
                figure("You paid", paid)
                    .padding(.top, 10)
                    .padding(.bottom, 8)
            }
            .padding(.horizontal, 16)
            .rotationEffect(.degrees(-1.2))
            slip {
                Overline(text: "Comes back", color: Palette.info)
                MoneyField(amount: $amount, currency: currency, prefix: "−", color: Palette.info, focus: $amountFocused)
                    .padding(.top, 4)
                if MoneyField.minor(amount, currency) > paid {
                    Text("More than you paid")
                        .font(Typeface.body(14))
                        .foregroundStyle(Palette.deny)
                }
            }
        }
    }

    /// Asking again or allowing it after all: a line written under the denied slip.
    private var answer: some View {
        slip {
            header
            figure("Asked for", detail.requestedAmountMinor)
                .padding(.top, 10)
            StampMark(verdict: .denied, date: detail.item.decidedAt ?? detail.item.at)
                .scaleEffect(0.62)
                .frame(height: 76)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Stamped denied")
            SlipRule().padding(.bottom, 4)
            TextField(kind == .appeal ? "What has changed?" : "Why allow it?",
                      text: $note, axis: .vertical)
                .font(Typeface.body(20, .medium))
                .foregroundStyle(Palette.ink)
                .lineLimit(1...4)
                .focused($noteFocused)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var header: some View {
        VStack(spacing: 2) {
            Text(name)
                .font(Typeface.display(20, relativeTo: .title3))
                .foregroundStyle(Palette.ink)
            if let shop = detail.item.merchantName, shop.caseInsensitiveCompare(name) != .orderedSame {
                Text(shop)
                    .font(Typeface.body(14))
                    .foregroundStyle(Palette.ink3)
            }
        }
        .multilineTextAlignment(.center)
    }

    private func figure(_ label: String, _ minor: Int) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack { Text(label); Spacer(); Text(Format.money(minor, currency)) }
            VStack(spacing: 2) { Text(label); Text(Format.money(minor, currency)) }
        }
        .font(Typeface.body(17))
        .monospacedDigit()
        .foregroundStyle(Palette.ink2)
        .accessibilityElement(children: .combine)
    }

    private func slip<C: View>(quiet: Bool = false, @ViewBuilder _ content: () -> C) -> some View {
        VStack(spacing: 0) { content() }
            .padding(.horizontal, 18)
            .padding(.top, 16)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity)
            .background(SlipShape(tooth: 7).fill(quiet ? Palette.surface2 : Palette.surface)
                .shadow(color: .black.opacity(0.12), radius: 8, y: 4))
    }

    private var title: String {
        switch kind {
        case .complete: "Mark as Bought"
        case .refund: "Record a Refund"
        case .appeal: "Ask Again"
        case .override: "Allow It"
        }
    }

    private var confirm: String {
        switch kind {
        case .complete: "Done"
        case .refund: "Record"
        case .appeal: "Ask"
        case .override: "Allow"
        }
    }

    private var hint: String {
        switch kind {
        case .complete:
            var s = "What you actually spent. A large overage goes back for approval."
            if let b = detail.bucket {
                s += " It comes out of \(b.name), which holds \(Format.money(b.balanceMinor, currency))."
            }
            return s
        case .refund:
            return "It shows in the ledger as its own entry, against this purchase."
        case .appeal:
            let who = detail.approvers.isEmpty ? "Whoever decides" : PurchaseDetailScreen.orList(detail.approvers.map(\.name))
            return "\(who) will see this next to the denial."
        case .override:
            return "This goes in the history, next to the denial."
        }
    }

    private var ready: Bool {
        switch kind {
        case .complete, .refund: MoneyField.isPositive(amount)
        case .appeal, .override: !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    private func send() async {
        busy = true
        defer { busy = false }
        var fields: [String: String] = [:]
        switch kind {
        case .complete:
            let f = DateFormatter()
            f.calendar = Calendar(identifier: .gregorian)
            f.timeZone = me.workspace.timeZone
            f.dateFormat = "yyyy-MM-dd"
            fields = ["finalAmount": amount, "finalDate": f.string(from: date)]
        case .refund:
            fields = ["refundAmount": amount]
        case .appeal, .override:
            fields = ["note": note.trimmingCharacters(in: .whitespacesAndNewlines)]
        }
        do {
            try await submit(fields)
            Haptics.success()
            dismiss()
        } catch {
            errorText = error.localizedDescription
        }
    }
}
