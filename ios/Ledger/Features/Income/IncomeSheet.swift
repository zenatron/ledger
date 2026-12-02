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
                    amountField.padding(.top, 8)

                    VStack(spacing: 0) {
                        TextField("Where from? Salary, a refund…", text: $source)
                            .font(Typeface.body(22, .medium))
                            .foregroundStyle(Palette.ink)
                            .focused($focus, equals: .source)
                            .submitLabel(.done)
                            .padding(.vertical, 14)
                        Rule()
                    }
                    .padding(.top, 8)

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

    private var currencySymbol: String {
        Format.money(0, me.workspace.currency).filter { !$0.isNumber && $0 != "." && $0 != "," && !$0.isWhitespace }
    }

    private var amountField: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text("+" + currencySymbol)
                .font(Typeface.display(40))
                .foregroundStyle(Palette.approve.opacity(0.7))
            TextField("0.00", text: $amount)
                .font(Typeface.display(56))
                .monospacedDigit()
                .foregroundStyle(Palette.approve)
                .keyboardType(.decimalPad)
                .focused($focus, equals: .amount)
                .onChange(of: amount) { _, v in
                    let clean = NewPurchaseSheet.sanitize(v)
                    if clean != v { amount = clean }
                }
                .accessibilityLabel("Amount")
        }
    }

    /// The household's calendar, so "the 1st" means their 1st.
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: me.workspace.timezone) ?? .current
        return c
    }

    private var dateString: String {
        let p = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", p.year ?? 2000, p.month ?? 1, p.day ?? 1)
    }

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
        amount = Self.decimal(e.amountMinor, e.currency)
        repeatMonthly = e.recurring
        let parts = e.receivedDate.split(separator: "-").compactMap { Int($0) }
        if parts.count == 3, let d = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12)) {
            date = d
        }
        monthDay = e.monthDay ?? 1
    }

    /// Minor units → "4200.00", the form's own decimal input.
    private static func decimal(_ minor: Int, _ currency: String) -> String {
        let f = NumberFormatter()
        f.numberStyle = .currency
        f.currencyCode = currency
        let digits = f.maximumFractionDigits
        let value = Decimal(minor) / pow(10, digits)
        let plain = NumberFormatter()
        plain.numberStyle = .decimal
        plain.usesGroupingSeparator = false
        plain.minimumFractionDigits = digits
        plain.maximumFractionDigits = digits
        plain.decimalSeparator = "."
        return plain.string(from: value as NSDecimalNumber) ?? ""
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
