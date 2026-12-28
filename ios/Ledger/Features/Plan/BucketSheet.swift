import SwiftUI

/// Start a bucket or change one of yours. An allowance's amount and schedule
/// are its owner's to set, so editing one leaves those alone, as the web does.
struct BucketSheet: View {
    enum Scope: Hashable { case anyone, onlyMe, choose }

    let me: Me
    let plan: BucketsPlan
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
    @State private var scope = Scope.anyone
    @State private var chosen: Set<String> = []
    @State private var busy = false
    @State private var errorText: String?
    @State private var archiving: Bucket?
    @FocusState private var amountFocused: Bool

    private var isAllowance: Bool { editing?.isAllowance == true }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    FormArt {
                        if let b = editing, b.isAllowance {
                            PigImage(color: Palette.tint(color ?? "#C9700A"), share: PigImage.share(held: b.balanceMinor, topUp: b.amountMinor))
                        } else {
                            PailImage(color: Palette.tint(color ?? "#C9700A"), share: share)
                                .coinDrop(Int(share * 100), mouth: 0.4)
                        }
                    }
                    if !isAllowance {
                        Text("Set aside each time")
                            .font(Typeface.body(15))
                            .foregroundStyle(Palette.ink3)
                            .frame(maxWidth: .infinity)
                            .padding(.top, 8)
                        MoneyField(amount: $amount, currency: me.workspace.currency, prefix: "+", focus: $amountFocused)
                    }
                    LineField(placeholder: "What's it for? A trip, a rainy day…", text: $name, large: true, centered: true)
                    ColorSwatches(hex: $color).padding(.top, 16)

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

                    if !isAllowance && others.count > 0 {
                        Overline(text: "Who can charge it").padding(.top, 24).padding(.bottom, 10)
                        Picker("Who can charge it", selection: $scope) {
                            Text("Anyone").tag(Scope.anyone)
                            Text("Only me").tag(Scope.onlyMe)
                            Text("Choose").tag(Scope.choose)
                        }
                        .pickerStyle(.segmented)
                        if scope == .choose {
                            VStack(spacing: 0) {
                                ForEach(others, id: \.id) { m in
                                    Toggle(m.displayName, isOn: Binding(
                                        get: { chosen.contains(m.id) },
                                        set: { if $0 { chosen.insert(m.id) } else { chosen.remove(m.id) } }))
                                        .font(Typeface.body(17))
                                        .foregroundStyle(Palette.ink)
                                        .tint(Palette.accent(hex: me.workspace.accent))
                                        .padding(.vertical, 10)
                                    Rule()
                                }
                            }
                            .padding(.top, 8)
                        }
                        Text(scopeHint)
                            .font(Typeface.body(13))
                            .foregroundStyle(Palette.ink3)
                            .padding(.top, 8)
                            .sensoryFeedback(.selection, trigger: scope)
                    }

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
                        Button(role: .destructive) { archiving = b } label: {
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
            .archiveBucketDialog($archiving, plan: plan) { b, to in await archive(b, into: to) }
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

    /// How full the pail is drawn: what's in it, or for a new one what the first
    /// top-up would do towards its goal.
    private var share: Double {
        let currency = me.workspace.currency
        let held = editing?.balanceMinor ?? MoneyField.minor(amount, currency)
        let cap = MoneyField.minor(goal, currency)
        guard held > 0 else { return 0 }
        return cap > 0 ? Double(held) / Double(cap) : 0.4
    }

    /// Everyone but the bucket's holder, who can always charge it.
    private var others: [BucketsPlan.Person] {
        plan.members.filter { $0.id != (editing?.memberId ?? me.member.id) }
    }

    private var scopeHint: String {
        switch scope {
        case .anyone: "Anyone in the workspace can charge a purchase to this bucket."
        case .onlyMe: "No one except you will be able to charge a purchase to this bucket."
        case .choose: "Only you and the people you pick can charge a purchase to this bucket."
        }
    }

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
        switch b.chargeMemberIds {
        case nil: scope = .anyone
        case let ids? where ids.isEmpty: scope = .onlyMe
        case let ids?: scope = .choose; chosen = Set(ids)
        }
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
        if !isAllowance && !others.isEmpty {
            fields["chargeScope"] = .one(scope == .anyone ? "anyone" : scope == .onlyMe ? "only-me" : "choose")
            if scope == .choose { fields["chargeMemberId"] = .many(chosen.sorted()) }
        }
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

    private func archive(_ b: Bucket, into to: Bucket?) async {
        guard let api = session.api else { return }
        busy = true
        defer { busy = false }
        do {
            var fields = ["bucketId": b.id]
            if let to { fields["transferTo"] = to.id }
            try await api.act("buckets", "archive", fields)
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

    private var minor: Int { MoneyField.minor(amount, bucket.currency) }

    private var after: Int { bucket.balanceMinor + (takeOut ? -minor : minor) }

    /// The pail fills and empties as the amount is typed.
    private var share: Double {
        guard after > 0 else { return 0 }
        if let goal = bucket.goalCapMinor, goal > 0 { return Double(after) / Double(goal) }
        return 0.6 * Double(after) / Double(max(after, bucket.balanceMinor, 1))
    }

    var body: some View {
        NavigationStack {
            ScrollView { VStack(alignment: .leading, spacing: 0) {
                Picker("Direction", selection: $takeOut) {
                    Text("Take money out").tag(true)
                    Text("Add money").tag(false)
                }
                .pickerStyle(.segmented)

                FormArt {
                    if bucket.isAllowance {
                        PigImage(color: Palette.tint(bucket.color ?? "#C9700A"), share: PigImage.share(held: after, topUp: bucket.amountMinor))
                            .coinDrop(after, mouth: 0.2)
                    } else {
                        PailImage(color: Palette.tint(bucket.color ?? "#C9700A"), share: share)
                            .coinDrop(after)
                    }
                }
                .padding(.top, 16)
                .animation(.snappy(duration: 0.3), value: after)
                MoneyField(amount: $amount, currency: bucket.currency, prefix: takeOut ? "−" : "+",
                           color: takeOut ? Palette.ink : Palette.approve, focus: $amountFocused)
                LineField(placeholder: "Note", text: $note, centered: true)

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
                SubmitButton(title: takeOut ? "Take it out" : "Add it", busy: busy, enabled: minor > 0) {
                    Task { await save() }
                }
                .padding(.top, 24)
            }
            .padding(20) }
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

/// An owner sets up someone's allowance, or changes the one they have: a pot
/// only they can spend from, topped up on a schedule. Overages come to an
/// owner to approve. The server rewrites their approval policy to match.
struct AllowanceSheet: View {
    let me: Me
    let plan: BucketsPlan
    /// The allowance being changed; nil to set up a new one.
    let existing: Bucket?
    var onSaved: () -> Void = {}

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss

    @State private var memberId: String?
    @State private var amount = ""
    @State private var schedule = Schedule()
    @State private var busy = false
    @State private var errorText: String?
    @FocusState private var amountFocused: Bool

    private var who: String {
        existing?.memberName ?? memberId.map { plan.name(of: $0) } ?? "They"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    // Theirs: it fills with one top-up as soon as there's an amount.
                    FormArt {
                        PigImage(color: Palette.tint(existing?.color ?? "#C9700A"), share: pigShare)
                            .coinDrop(Int(pigShare * 100), mouth: 0.2)
                    }
                    .padding(.top, 8)
                    Text("\(who) get\(existing == nil && memberId == nil ? "" : "s") a bucket only they can spend from, topped up on this schedule. Overages must be approved by an owner.")
                        .font(Typeface.body(14))
                        .foregroundStyle(Palette.ink2)
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.surface2))
                        .padding(.top, 12)

                    if existing == nil {
                        Rule().padding(.top, 20)
                        let layout = typeSize.isAccessibilitySize
                            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                            : AnyLayout(HStackLayout())
                        layout {
                            Text("For").foregroundStyle(Palette.ink3)
                            if !typeSize.isAccessibilitySize { Spacer() }
                            Picker("For", selection: $memberId) {
                                Text("Choose someone").tag(String?.none)
                                ForEach(plan.withoutAllowance, id: \.id) { Text($0.displayName).tag(Optional($0.id)) }
                            }
                            .tint(Palette.ink)
                        }
                        .font(Typeface.body(17))
                        .padding(.vertical, 6)
                        Rule()
                    }

                    Overline(text: "Amount each time").padding(.top, 24)
                    MoneyField(amount: $amount, currency: me.workspace.currency, prefix: "+", focus: $amountFocused)

                    ScheduleEditor(schedule: $schedule, me: me).padding(.top, 16)

                    if let errorText {
                        Text(errorText)
                            .font(Typeface.body(15))
                            .foregroundStyle(Palette.deny)
                            .padding(.top, 16)
                    }

                    SubmitButton(title: existing == nil ? "Set up allowance" : "Change allowance", busy: busy, enabled: canSave) {
                        Task { await save() }
                    }
                    .padding(.top, 24)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 32)
            }
            .scrollDismissesKeyboard(.immediately)
            .paperBackground()
            .navigationTitle(existing == nil ? "New allowance" : "Change allowance")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(existing == nil ? "Set up" : "Save") { Task { await save() } }
                        .buttonStyle(.glassProminent)
                        .disabled(busy || !canSave)
                }
            }
            .onAppear(perform: prefill)
            .sensoryFeedback(.error, trigger: errorText) { _, new in new != nil }
        }
        .interactiveDismissDisabled(busy)
    }

    private var canSave: Bool { (existing != nil || memberId != nil) && MoneyField.isPositive(amount) }

    private var pigShare: Double {
        let topUp = MoneyField.minor(amount, me.workspace.currency)
        guard let existing else { return topUp > 0 ? 1 : 0 }
        return PigImage.share(held: existing.balanceMinor, topUp: topUp)
    }

    private func prefill() {
        guard amount.isEmpty else { return }
        if let b = existing {
            amount = MoneyField.decimal(b.amountMinor, b.currency)
            schedule = Schedule(freq: b.freq, interval: b.interval, byDay: b.byDay, monthDay: b.monthDay,
                                start: me.date(ymd: b.startDate))
        } else if plan.withoutAllowance.count == 1 {
            memberId = plan.withoutAllowance[0].id
        }
    }

    private func save() async {
        guard canSave, let api = session.api, let target = existing?.memberId ?? memberId else { return }
        var fields = schedule.fields(me)
        fields["memberId"] = .one(target)
        fields["amount"] = .one(amount)
        busy = true
        defer { busy = false }
        do {
            try await api.act("buckets", "allowance", fields: fields)
            Haptics.success()
            onSaved()
            dismiss()
        } catch {
            session.handle(error)
            errorText = error.localizedDescription
        }
    }
}
