import SwiftUI

/// Add a recurring charge, change one of yours, or start an ended one again.
/// The web's Recurring form, field for field, so its validation applies as is.
struct RecurringSheet: View {
    enum Mode { case create, edit(RecurringRule), restart(RecurringRule) }

    let me: Me
    let plan: RecurringPlan
    let mode: Mode
    var onSaved: () -> Void = {}

    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss

    @State private var amount = ""
    @State private var itemName = ""
    @State private var schedule = Schedule()
    @State private var categoryId: String?
    @State private var bucketId: String?
    @State private var autoComplete = true
    @State private var backfill = false
    @State private var busy = false
    @State private var errorText: String?
    @State private var confirm: Confirm?
    @FocusState private var amountFocused: Bool

    private enum Confirm: Identifiable { case end, delete; var id: Self { self } }

    private var rule: RecurringRule? {
        switch mode {
        case .create: nil
        case .edit(let r), .restart(let r): r
        }
    }

    private var isCreate: Bool { rule == nil }
    private var isRestart: Bool { if case .restart = mode { true } else { false } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    FormArt {
                        let category = plan.categories.first { $0.id == categoryId }
                        ServiceMark(label: itemName, emoji: category?.icon, size: 72)
                    }
                    MoneyField(amount: $amount, currency: me.workspace.currency, focus: $amountFocused)
                    LineField(placeholder: "What is it? A streaming service…", text: $itemName, large: true, centered: true)
                    if let yearly {
                        Text(yearly)
                            .font(Typeface.body(15))
                            .monospacedDigit()
                            .foregroundStyle(Palette.ink3)
                            .frame(maxWidth: .infinity)
                            .padding(.top, 12)
                    }

                    ScheduleEditor(schedule: $schedule, me: me).padding(.top, 24)

                    if !plan.categories.isEmpty {
                        Overline(text: "Category").padding(.top, 24).padding(.bottom, 10)
                        categoryChips
                    }

                    Overline(text: "Details").padding(.top, 24).padding(.bottom, 4)
                    Rule()
                    if !plan.buckets.isEmpty {
                        HStack {
                            Text("Charge to").foregroundStyle(Palette.ink3)
                            Spacer()
                            Picker("Charge to", selection: $bucketId) {
                                Text("No bucket").tag(String?.none)
                                ForEach(plan.buckets) { Text($0.name).tag(Optional($0.id)) }
                            }
                            .tint(Palette.ink)
                        }
                        .font(Typeface.body(17))
                        .padding(.vertical, 6)
                        Rule()
                    }
                    HintToggle(
                        title: "It's the same amount every time",
                        hint: autoComplete ? "Recorded for you on the day, at this amount."
                                           : "Each charge waits for you to enter what you were actually billed.",
                        isOn: $autoComplete)
                    if isCreate {
                        HintToggle(
                            title: "Add the charges I've already missed",
                            hint: startsInPast ? "Fills in every occurrence since \(Format.day(schedule.start))."
                                               : "Set the start date in the past to fill in charges you already missed.",
                            isOn: $backfill)
                            .disabled(!startsInPast)
                            .opacity(startsInPast ? 1 : 0.55)
                    }

                    if let errorText {
                        Text(errorText)
                            .font(Typeface.body(15))
                            .foregroundStyle(Palette.deny)
                            .padding(.top, 16)
                    }

                    SubmitButton(title: submitTitle, busy: busy, enabled: canSave) { Task { await save() } }
                        .padding(.top, 24)

                    if case .edit = mode {
                        Button(role: .destructive) { confirm = .end } label: {
                            Text("End this charge").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(OutlineButtonStyle(tint: Palette.deny))
                        .padding(.top, 12)
                    }
                    if isRestart {
                        Button(role: .destructive) { confirm = .delete } label: {
                            Text("Delete for good").frame(maxWidth: .infinity)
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
            .navigationTitle(isCreate ? "New recurring charge" : isRestart ? "Start again" : "Edit charge")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isCreate ? "Add" : isRestart ? "Start" : "Save") { Task { await save() } }
                        .buttonStyle(.glassProminent)
                        .disabled(busy || !canSave)
                }
            }
            .confirmationDialog(confirmTitle, isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }),
                                titleVisibility: .visible, presenting: confirm) { c in
                switch c {
                case .end: Button("End it", role: .destructive) { Task { await run("end") } }
                case .delete: Button("Delete", role: .destructive) { Task { await run("remove") } }
                }
            } message: { c in
                switch c {
                case .end: Text("No more charges are made. What it already cost stays in the ledger.")
                case .delete: Text("The rule and its record go. Charges it already made stay in the ledger.")
                }
            }
            .onAppear(perform: prefill)
            .task {
                guard isCreate else { return }
                try? await Task.sleep(for: .milliseconds(350))
                if amount.isEmpty { amountFocused = true }
            }
            .onChange(of: startsInPast) { _, past in if !past { backfill = false } }
            .sensoryFeedback(.error, trigger: errorText) { _, new in new != nil }
        }
        .interactiveDismissDisabled(busy)
    }

    private var startsInPast: Bool { me.ymd(schedule.start) < me.ymd(.now) }

    /// What it adds up to, which is easy to miss in a small monthly figure.
    private var yearly: String? {
        let minor = MoneyField.minor(amount, me.workspace.currency)
        guard minor > 0, schedule.timesAYear > 1 else { return nil }
        let year = Int((Double(minor) * schedule.timesAYear).rounded())
        return "About \(Format.money(year, me.workspace.currency)) a year"
    }

    private var submitTitle: String {
        isCreate ? "Add recurring charge" : isRestart ? "Start it again" : "Save changes"
    }

    private var confirmTitle: String {
        switch confirm {
        case .end: "End \(rule?.itemName ?? "this charge")?"
        case .delete: "Delete \(rule?.itemName ?? "this charge") for good?"
        case nil: ""
        }
    }

    private var canSave: Bool {
        !itemName.trimmingCharacters(in: .whitespaces).isEmpty && MoneyField.isPositive(amount)
    }

    private var categoryChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(plan.categories) { c in
                    let on = categoryId == c.id
                    Button { categoryId = on ? nil : c.id } label: {
                        HStack(spacing: 6) {
                            if let icon = c.icon { Text(icon) }
                            Text(c.name)
                        }
                        .font(Typeface.body(15, on ? .semibold : .regular))
                        .foregroundStyle(on ? Palette.paper : Palette.ink)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 40)
                        .background(Capsule().fill(on ? Palette.ink : Palette.surface))
                        .overlay(Capsule().strokeBorder(on ? .clear : Palette.hairlineStrong, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(.horizontal, 20)
        }
        .padding(.horizontal, -20)
        .sensoryFeedback(.selection, trigger: categoryId)
    }

    private func prefill() {
        guard let r = rule, itemName.isEmpty else { return }
        itemName = r.itemName
        amount = MoneyField.decimal(r.amountMinor, r.currency)
        schedule = Schedule(freq: r.freq, interval: r.interval, byDay: r.byDay, monthDay: r.monthDay,
                            start: isRestart ? .now : me.date(ymd: r.startDate))
        if isRestart, schedule.freq == "monthly" || schedule.freq == "yearly", r.monthDay == nil {
            schedule.monthDay = me.calendar.component(.day, from: schedule.start)
        }
        categoryId = r.categoryId
        bucketId = plan.buckets.contains { $0.id == r.bucketId } ? r.bucketId : nil
        autoComplete = r.autoComplete
    }

    private func save() async {
        guard canSave else { return }
        var fields = schedule.fields(me)
        fields["itemName"] = .one(itemName.trimmingCharacters(in: .whitespaces))
        fields["amount"] = .one(amount)
        fields["categoryId"] = .one(categoryId ?? "")
        if !plan.buckets.isEmpty { fields["bucketId"] = .one(bucketId ?? "") }
        if autoComplete { fields["autoComplete"] = "on" }
        if isCreate && backfill { fields["backfill"] = "on" }
        if let r = rule { fields["ruleId"] = .one(r.id) }
        await run(isCreate ? "create" : isRestart ? "restart" : "edit", fields: fields)
    }

    private func run(_ action: String, fields: [String: FormValue]? = nil) async {
        guard let api = session.api else { return }
        busy = true
        defer { busy = false }
        do {
            try await api.act("plan", action, fields: fields ?? ["ruleId": .one(rule?.id ?? "")])
            action == "end" || action == "remove" ? Haptics.warning() : Haptics.success()
            onSaved()
            dismiss()
        } catch {
            session.handle(error)
            errorText = error.localizedDescription
        }
    }
}
