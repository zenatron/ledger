import SwiftUI

/// Start a bucket or change one of yours. An allowance's amount and schedule
/// are its owner's to set, so editing one leaves those alone, as the web does.
struct BucketSheet: View {
    let me: Me
    let editing: Bucket?
    var onSaved: () -> Void = {}

    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var amount = ""
    @State private var schedule = Schedule()
    @State private var goal = ""
    @State private var color: String?
    @State private var backfill = false
    @State private var busy = false
    @State private var errorText: String?
    @State private var confirmArchive = false
    @FocusState private var amountFocused: Bool

    private var isAllowance: Bool { editing?.isAllowance == true }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if !isAllowance {
                        Overline(text: "Set aside each time").padding(.top, 8)
                        MoneyField(amount: $amount, currency: me.workspace.currency, prefix: "+", focus: $amountFocused)
                    }
                    LineField(placeholder: "What's it for? A trip, a rainy day…", text: $name, large: true)
                        .padding(.top, 8)

                    if !isAllowance {
                        ScheduleEditor(schedule: $schedule, me: me).padding(.top, 24)
                    }

                    Overline(text: "Goal").padding(.top, 24).padding(.bottom, 4)
                    Rule()
                    HStack {
                        Text("Save up to").foregroundStyle(Palette.ink3)
                        Spacer()
                        TextField("No goal", text: $goal)
                            .multilineTextAlignment(.trailing)
                            .keyboardType(.decimalPad)
                            .monospacedDigit()
                            .foregroundStyle(Palette.ink)
                            .onChange(of: goal) { _, v in
                                let clean = NewPurchaseSheet.sanitize(v)
                                if clean != v { goal = clean }
                            }
                    }
                    .font(Typeface.body(17))
                    .padding(.vertical, 14)
                    Rule()

                    if editing == nil {
                        HintToggle(
                            title: "Add what I'd have saved already",
                            hint: startsInPast ? "Fills in every accrual since \(Format.day(schedule.start))."
                                               : "Set the start date in the past to fill in accruals you missed.",
                            isOn: $backfill)
                            .disabled(!startsInPast)
                            .opacity(startsInPast ? 1 : 0.55)
                    }

                    Overline(text: "Color").padding(.top, 24).padding(.bottom, 12)
                    ColorSwatches(hex: $color)

                    if isAllowance {
                        Text("The amount and schedule of an allowance are set by an owner.")
                            .font(Typeface.body(14))
                            .foregroundStyle(Palette.ink3)
                            .padding(.top, 16)
                    }

                    if let errorText {
                        Text(errorText)
                            .font(Typeface.body(15))
                            .foregroundStyle(Palette.deny)
                            .padding(.top, 16)
                    }

                    SubmitButton(title: editing == nil ? "Create bucket" : "Save changes", busy: busy, enabled: canSave) {
                        Task { await save() }
                    }
                    .padding(.top, 24)

                    if let b = editing, !b.isAllowance {
                        Button(role: .destructive) { confirmArchive = true } label: {
                            Text("Archive").frame(maxWidth: .infinity)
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
            .navigationTitle(editing == nil ? "New bucket" : "Edit bucket")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(editing == nil ? "Create" : "Save") { Task { await save() } }
                        .buttonStyle(.glassProminent)
                        .disabled(busy || !canSave)
                }
            }
            .confirmationDialog("Archive \(editing?.name ?? "this bucket")?", isPresented: $confirmArchive, titleVisibility: .visible) {
                Button("Archive", role: .destructive) { Task { await archive() } }
            } message: {
                Text("Its balance and history stay, but it stops accruing.")
            }
            .onAppear(perform: prefill)
            .task {
                guard editing == nil else { return }
                try? await Task.sleep(for: .milliseconds(350))
                if amount.isEmpty { amountFocused = true }
            }
            .onChange(of: startsInPast) { _, past in if !past { backfill = false } }
            .sensoryFeedback(.error, trigger: errorText) { _, new in new != nil }
        }
        .interactiveDismissDisabled(busy)
    }

    private var startsInPast: Bool { me.ymd(schedule.start) < me.ymd(.now) }

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty && (isAllowance || MoneyField.isPositive(amount))
    }

    private func prefill() {
        guard let b = editing, name.isEmpty else { return }
        name = b.name
        amount = MoneyField.decimal(b.amountMinor, b.currency)
        schedule = Schedule(freq: b.freq, interval: b.interval, byDay: b.byDay, monthDay: b.monthDay,
                            start: me.date(ymd: b.startDate))
        goal = b.goalCapMinor.map { MoneyField.decimal($0, b.currency) } ?? ""
        color = b.color
    }

    private func save() async {
        guard canSave, let api = session.api else { return }
        var fields: [String: FormValue] = isAllowance ? [:] : schedule.fields(me)
        fields["name"] = .one(name.trimmingCharacters(in: .whitespaces))
        if !isAllowance { fields["amount"] = .one(amount) }
        fields["goalCap"] = .one(goal)
        fields["color"] = .one(color ?? "")
        if editing == nil && backfill { fields["backfill"] = "on" }
        if let b = editing { fields["bucketId"] = .one(b.id) }
        busy = true
        defer { busy = false }
        do {
            try await api.act("buckets", editing == nil ? "create" : "edit", fields: fields)
            Haptics.success()
            onSaved()
            dismiss()
        } catch {
            session.handle(error)
            errorText = error.localizedDescription
        }
    }

    private func archive() async {
        guard let b = editing, let api = session.api else { return }
        busy = true
        defer { busy = false }
        do {
            try await api.act("buckets", "archive", ["bucketId": b.id])
            Haptics.warning()
            onSaved()
            dismiss()
        } catch {
            session.handle(error)
            errorText = error.localizedDescription
        }
    }
}

/// Take money out of a bucket, or put some in by hand.
struct MoveMoneySheet: View {
    let me: Me
    let bucket: Bucket
    var onSaved: () -> Void = {}

    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss

    @State private var takeOut = true
    @State private var amount = ""
    @State private var note = ""
    @State private var busy = false
    @State private var errorText: String?
    @FocusState private var amountFocused: Bool

    private var minor: Int {
        let f = NumberFormatter()
        f.numberStyle = .currency
        f.currencyCode = bucket.currency
        let v = (Decimal(string: amount) ?? 0) * pow(10, f.maximumFractionDigits)
        return NSDecimalNumber(decimal: v).intValue
    }

    private var after: Int { bucket.balanceMinor + (takeOut ? -minor : minor) }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 0) {
                Picker("Direction", selection: $takeOut) {
                    Text("Take money out").tag(true)
                    Text("Add money").tag(false)
                }
                .pickerStyle(.segmented)

                MoneyField(amount: $amount, currency: bucket.currency, prefix: takeOut ? "−" : "+",
                           color: takeOut ? Palette.ink : Palette.approve, focus: $amountFocused)
                    .padding(.top, 16)
                LineField(placeholder: "Note", text: $note)

                SummaryNote(text: "\(bucket.name): \(Format.money(bucket.balanceMinor, bucket.currency)) → \(Format.money(after, bucket.currency))")
                    .padding(.top, 16)
                    .monospacedDigit()
                if takeOut && after < 0 && minor > 0 {
                    Text("That's more than is in it. The bucket goes overdrawn, and the next top-up pays that back first.")
                        .font(Typeface.body(13))
                        .foregroundStyle(Palette.pending)
                        .padding(.top, 10)
                }

                if let errorText {
                    Text(errorText)
                        .font(Typeface.body(15))
                        .foregroundStyle(Palette.deny)
                        .padding(.top, 16)
                }
                Spacer()
                SubmitButton(title: takeOut ? "Take it out" : "Add it", busy: busy, enabled: minor > 0) {
                    Task { await save() }
                }
            }
            .padding(20)
            .paperBackground()
            .navigationTitle(bucket.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) { dismiss() }
                }
            }
            .task {
                try? await Task.sleep(for: .milliseconds(350))
                amountFocused = true
            }
            .sensoryFeedback(.selection, trigger: takeOut)
            .sensoryFeedback(.error, trigger: errorText) { _, new in new != nil }
        }
        .presentationDetents([.medium, .large])
        .interactiveDismissDisabled(busy)
    }

    private func save() async {
        guard minor > 0, let api = session.api else { return }
        busy = true
        defer { busy = false }
        var fields = ["bucketId": bucket.id, "amount": amount, "type": takeOut ? "withdrawal" : "adjustment"]
        if !note.trimmingCharacters(in: .whitespaces).isEmpty { fields["note"] = note }
        do {
            try await api.act("buckets", "adjust", fields)
            Haptics.success()
            onSaved()
            dismiss()
        } catch {
            session.handle(error)
            errorText = error.localizedDescription
        }
    }
}
