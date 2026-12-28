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
                VStack(alignment: .leading, spacing: 0) {
                    switch kind {
                    case .complete, .refund:
                        FormArt {
                            ServiceMark(label: ServiceMark.known(detail.item.merchantName, detail.item.itemName),
                                        emoji: detail.item.category?.icon, symbol: "bag", size: 64)
                        }
                        .frame(height: 80)
                        Text(detail.item.itemName ?? detail.item.merchantName ?? "This purchase")
                            .font(Typeface.body(17))
                            .foregroundStyle(Palette.ink2)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity)
                        MoneyField(amount: $amount, currency: currency, prefix: kind == .refund ? "−" : "",
                                   color: kind == .refund ? Palette.info : Palette.ink, focus: $amountFocused)
                        if kind == .complete {
                            Rule().padding(.top, 8)
                            DatePicker("Bought on", selection: $date, in: ...Date.now, displayedComponents: .date)
                                .font(Typeface.body(17))
                                .foregroundStyle(Palette.ink3)
                                .tint(accent)
                                .padding(.vertical, 6)
                            Rule()
                        }
                    case .appeal, .override:
                        TextField(kind == .appeal ? "What has changed?" : "Why are you allowing it?",
                                  text: $note, axis: .vertical)
                            .font(Typeface.body(22, .medium))
                            .foregroundStyle(Palette.ink)
                            .lineLimit(1...4)
                            .focused($noteFocused)
                            .padding(.vertical, 12)
                        Rule()
                    }

                    Text(hint)
                        .font(Typeface.body(14))
                        .foregroundStyle(Palette.ink3)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 14)

                    if let errorText {
                        Text(errorText)
                            .font(Typeface.body(15))
                            .foregroundStyle(Palette.deny)
                            .padding(.top, 12)
                    }
                }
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
            let paid = detail.finalAmountMinor ?? detail.requestedAmountMinor
            return "Money that came back. It shows in the ledger as its own entry, against the \(Format.money(paid, currency)) you paid."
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
