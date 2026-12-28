import SwiftUI

/// Add income, or change one of your own entries. The same fields the web
/// form posts, so the server's validation (and its wording) applies as is.
struct IncomeSheet: View {
    let me: Me
    let editing: IncomeEntry?
    var onSaved: () -> Void = {}

    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @Environment(\.ledgerAccent) private var accent

    @State private var amount = ""
    @State private var source = ""
    @State private var repeatMonthly = false
    @State private var date = Date.now
    @State private var monthDay = 1
    @State private var note = ""
    @State private var busy = false
    @State private var errorText: String?
    @State private var confirmRemove = false
    @FocusState private var focus: Field?

    private enum Field { case amount, source, note }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    FormArt { art }
                    amountField

                    VStack(spacing: 0) {
                        TextField("Where from? Salary, a refund…", text: $source)
                            .font(Typeface.body(22, .medium))
                            .foregroundStyle(Palette.ink)
                            .focused($focus, equals: .source)
                            .submitLabel(.done)
                            .multilineTextAlignment(.center)
                            .padding(.vertical, 14)
                        Rule()
                    }

                    Overline(text: "How often").padding(.top, 24).padding(.bottom, 10)
                    Picker("How often", selection: $repeatMonthly) {
                        Text("One-off").tag(false)
                        Text("Monthly").tag(true)
                    }
                    .pickerStyle(.segmented)

                    Rule().padding(.top, 16)
                    HStack {
                        Text(repeatMonthly ? "Starting" : "Received on").foregroundStyle(Palette.ink3)
                        Spacer()
                        DatePicker("Date", selection: $date, displayedComponents: .date).labelsHidden()
                    }
                    .font(Typeface.body(17))
                    .padding(.vertical, 8)
                    Rule()

                    if repeatMonthly {
                        HStack {
                            Text("Paid on").foregroundStyle(Palette.ink3)
                            Spacer()
                            Picker("Paid on", selection: $monthDay) {
                                ForEach(1...31, id: \.self) { Text(Self.ordinal($0)).tag($0) }
                                Text("Last day").tag(-1)
                            }
                            .tint(Palette.ink)
                        }
                        .font(Typeface.body(17))
                        .padding(.vertical, 6)
                        Rule()
                    }

                    if editing == nil {
                        TextField("Note", text: $note, axis: .vertical)
                            .font(Typeface.body(17))
                            .foregroundStyle(Palette.ink)
                            .lineLimit(1...4)
                            .focused($focus, equals: .note)
                            .padding(.vertical, 14)
                        Rule()
                    }

                    Text(summary)
                        .font(Typeface.body(14))
                        .foregroundStyle(Palette.ink)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(accent.opacity(0.1)))
                        .padding(.top, 16)
                        .animation(.easeOut(duration: 0.15), value: summary)

                    if let errorText {
                        Text(errorText)
                            .font(Typeface.body(15))
                            .foregroundStyle(Palette.deny)
                            .padding(.top, 16)
                    }

                    Button { Task { await save() } } label: {
                        HStack(spacing: 10) {
                            if busy { ProgressView().tint(Palette.paper) }
                            Text(editing == nil ? "Add income" : "Save changes")
                        }
                    }
                    .buttonStyle(InkButtonStyle())
                    .disabled(busy || !canSave)
                    .opacity(canSave ? 1 : 0.5)
                    .padding(.top, 24)

                    if editing != nil {
                        Button(role: .destructive) { confirmRemove = true } label: {
                            Text("Remove").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(OutlineButtonStyle(tint: Palette.deny))
                        .padding(.top, 12)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 32)
            }
            .scrollDismissesKeyboard(.immediately)
            .paperBackground()
            .navigationTitle(editing == nil ? "New income" : "Edit income")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(editing == nil ? "Add" : "Save") { Task { await save() } }
                        .buttonStyle(.glassProminent)
                        .disabled(busy || !canSave)
                }
            }
            .confirmationDialog("Remove \(editing?.source ?? "this income")?", isPresented: $confirmRemove, titleVisibility: .visible) {
                Button("Remove", role: .destructive) { Task { await remove() } }
            }
            .onAppear(perform: prefill)
            .task {
                guard editing == nil else { return }
                try? await Task.sleep(for: .milliseconds(350))
                if focus == nil && amount.isEmpty { focus = .amount }
            }
            .onChange(of: date) { _, d in
                // A new monthly entry is paid on the day it starts, until told otherwise.
                if editing == nil { monthDay = min(calendar.component(.day, from: d), 28) }
            }
            .sensoryFeedback(.selection, trigger: repeatMonthly)
            .sensoryFeedback(.error, trigger: errorText) { _, new in new != nil }
        }
        .interactiveDismissDisabled(busy)
    }

    private var amountField: some View {
        AmountEntry(amount: $amount, currency: me.workspace.currency, prefix: "+", color: Palette.approve) {
            TextField("0.00", text: $amount).focused($focus, equals: .amount)
        }
        .onTapGesture { focus = .amount }
    }

    /// A one-off comes in an envelope, open once its day has come; a regular
    /// one is a stack that grows with the figure.
    @ViewBuilder
    private var art: some View {
        if repeatMonthly {
            let perCoin = 500 * MoneyField.minor("1", me.workspace.currency)
            let coins = min(9, CoinScale.coins(MoneyField.minor(amount, me.workspace.currency), value: perCoin))
            Color.clear
                .frame(width: 96, height: 104)
                .overlay(alignment: .bottom) { Image("stack-\(coins)").resizable().aspectRatio(1 / 1.6, contentMode: .fill) }
                .clipped()
                .coinDrop(coins, mouth: 0.55)
        } else {
            Image(dateString > me.ymd(.now) ? "envelope-sealed" : "envelope-open").resizable().scaledToFit()
        }
    }

    private var calendar: Calendar { me.calendar }

    private var dateString: String { me.ymd(date) }

    private var summary: String {
        if repeatMonthly {
            return "Every month on the \(monthDay == -1 ? "last day" : Self.ordinal(monthDay))"
        }
        var c = Date.FormatStyle.dateTime.month(.wide).day().year()
        c.timeZone = calendar.timeZone
        return "One-off on \(date.formatted(c))"
    }

    private var canSave: Bool {
        !source.trimmingCharacters(in: .whitespaces).isEmpty && (Decimal(string: amount) ?? 0) > 0
    }

    static func ordinal(_ n: Int) -> String {
        let s = (11...13).contains(n % 100) ? "th" : ["th", "st", "nd", "rd"][safe: n % 10] ?? "th"
        return "\(n)\(s)"
    }

    private func prefill() {
        guard let e = editing, amount.isEmpty else { return }
        source = e.source
        amount = MoneyField.decimal(e.amountMinor, e.currency)
        repeatMonthly = e.recurring
        if let d = me.date(ymd: e.receivedDate) { date = d }
        monthDay = e.monthDay ?? 1
    }

    private func save() async {
        guard canSave, let api = session.api else { return }
        busy = true
        defer { busy = false }
        var fields = [
            "source": source.trimmingCharacters(in: .whitespaces),
            "amount": amount,
            "date": dateString,
            "repeat": repeatMonthly ? "monthly" : "once"
        ]
        if repeatMonthly { fields["monthDay"] = String(monthDay) }
        if let editing {
            fields["incomeId"] = editing.id
        } else if !note.trimmingCharacters(in: .whitespaces).isEmpty {
            fields["note"] = note
        }
        do {
            try await api.act("income", editing == nil ? "add" : "edit", fields)
            Haptics.success()
            onSaved()
            dismiss()
        } catch {
            session.handle(error)
            errorText = error.localizedDescription
        }
    }

    private func remove() async {
        guard let editing, let api = session.api else { return }
        busy = true
        defer { busy = false }
        do {
            try await api.act("income", "remove", ["incomeId": editing.id])
            Haptics.warning()
            onSaved()
            dismiss()
        } catch {
            session.handle(error)
            errorText = error.localizedDescription
        }
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
