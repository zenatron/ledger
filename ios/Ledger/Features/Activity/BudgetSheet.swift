import SwiftUI

/// Set a budget, now or from a month (or week) ahead: the web Activity page's
/// "+ New budget" form, posted as is so its validation and wording apply.
struct BudgetSheet: View {
    /// An existing budget being changed: its scope and amount to start from.
    struct Preset: Identifiable, Hashable {
        let categoryId: String
        let amountMinor: Int
        var id: String { categoryId }
    }

    let activity: Activity
    var preset: Preset? = nil
    var onSaved: () -> Void = {}

    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @Environment(\.ledgerAccent) private var accent

    @State private var amount = ""
    @State private var categoryId = ""
    @State private var cadence = "month"
    @State private var month = ""
    @State private var week = ""
    @State private var busy = false
    @State private var errorText: String?
    @FocusState private var amountFocused: Bool

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    MoneyField(amount: $amount, currency: activity.currency, focus: $amountFocused)
                        .padding(.top, 8)

                    gauge.padding(.top, 6)

                    Rule().padding(.top, 16)
                    pickerRow("Scope", selection: $categoryId) {
                        Text("Everything").tag("")
                        ForEach(activity.allCategories) { c in
                            Text([c.icon?.inColour, c.name].compactMap { $0 }.joined(separator: " ")).tag(c.id)
                        }
                    }
                    Rule()

                    Overline(text: "Cadence").padding(.top, 24).padding(.bottom, 10)
                    Picker("Cadence", selection: $cadence) {
                        Text("Monthly").tag("month")
                        Text("Weekly").tag("week")
                    }
                    .pickerStyle(.segmented)

                    Rule().padding(.top, 16)
                    if cadence == "week" {
                        pickerRow("Starts", selection: $week) {
                            ForEach(activity.budgetWeeks) { Text($0.label).tag($0.value) }
                        }
                    } else {
                        pickerRow("Starts", selection: $month) {
                            ForEach(activity.budgetMonths) { Text($0.label).tag($0.value) }
                        }
                    }
                    Rule()

                    SummaryNote(text: preset == nil
                        ? "Applies from that \(cadence) onward until you set another."
                        : "The new amount applies from that \(cadence) onward; earlier \(cadence)s keep theirs.")
                        .padding(.top, 16)

                    if let errorText {
                        Text(errorText)
                            .font(Typeface.body(15))
                            .foregroundStyle(Palette.deny)
                            .padding(.top, 16)
                    }

                    SubmitButton(title: "Save budget", busy: busy, enabled: canSave) { Task { await save() } }
                        .padding(.top, 24)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 32)
            }
            .scrollDismissesKeyboard(.immediately)
            .paperBackground()
            .navigationTitle(preset == nil ? "New budget" : "Change budget")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { await save() } }
                        .buttonStyle(.glassProminent)
                        .disabled(busy || !canSave)
                }
            }
            .onAppear {
                // The week view probably means a weekly cap, the month view a monthly one.
                cadence = activity.meta.period == "week" ? "week" : "month"
                if let preset {
                    categoryId = preset.categoryId
                    amount = MoneyField.decimal(preset.amountMinor, activity.currency)
                }
                month = activity.budgetMonths.first?.value ?? ""
                week = activity.budgetWeeks.first?.value ?? ""
            }
            .task {
                try? await Task.sleep(for: .milliseconds(350))
                if amount.isEmpty { amountFocused = true }
            }
            .sensoryFeedback(.selection, trigger: cadence)
            .sensoryFeedback(.error, trigger: errorText) { _, new in new != nil }
        }
        .interactiveDismissDisabled(busy)
    }

    /// What's gone out so far in the window being looked at, when it's the
    /// current one and the same length as the budget.
    private var spent: Int? {
        guard activity.meta.nextQuery == nil, activity.meta.period == cadence else { return nil }
        if categoryId.isEmpty { return activity.budget?.actualMinor ?? activity.totalMinor }
        return activity.budgets.first { $0.categoryId == categoryId }?.actualMinor
            ?? activity.categories.first { $0.categoryId == categoryId }?.totalMinor ?? 0
    }

    /// The tube this budget would be: filling up as the amount is typed.
    private var gauge: some View {
        let minor = MoneyField.minor(amount, activity.currency)
        let color = activity.categories.first { $0.categoryId == categoryId }?.color
        return VStack(spacing: 6) {
            CoinGauge(share: minor > 0 ? Double(max(spent ?? 0, 0)) / Double(minor) : 0,
                      color: color.map { Palette.tint($0) } ?? accent)
            if let spent {
                let so = "\(Format.money(spent, activity.currency)) spent so far this \(cadence)"
                Text(minor <= 0 ? so : spent > minor
                     ? "\(so), \(Format.money(spent - minor, activity.currency)) over"
                     : "\(so), \(Format.money(minor - spent, activity.currency)) left")
                    .font(Typeface.body(14, relativeTo: .subheadline))
                    .monospacedDigit()
                    .foregroundStyle(minor > 0 && spent > minor ? Palette.deny : Palette.ink3)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private var canSave: Bool { MoneyField.isPositive(amount) }

    private func pickerRow<C: View>(_ title: String, selection: Binding<String>, @ViewBuilder content: () -> C) -> some View {
        HStack {
            Text(title).foregroundStyle(Palette.ink3)
            Spacer()
            Picker(title, selection: selection, content: content)
                .tint(Palette.ink)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge) // the menu's label can't grow taller
        }
        .font(Typeface.body(17))
        .padding(.vertical, 6)
    }

    private func save() async {
        guard let api = session.api, canSave else { return }
        busy = true
        defer { busy = false }
        var fields = ["amount": amount, "period": cadence, "categoryId": categoryId]
        if cadence == "week" { fields["effectiveWeek"] = week } else { fields["effectiveMonth"] = month }
        do {
            try await api.act("activity", "setBudget", fields)
            Haptics.success()
            onSaved()
            dismiss()
        } catch {
            session.handle(error)
            errorText = error.localizedDescription
        }
    }
}
