import SwiftUI

// The pieces every Plan and Income form shares, so a charge, a bucket and an
// income entry are filled in the same way.

extension Me {
    /// The household's calendar, so "the 1st" means their 1st.
    var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: workspace.timezone) ?? .current
        return c
    }

    /// A day as the web forms post it: "YYYY-MM-DD", in the household's zone.
    func ymd(_ date: Date) -> String {
        let p = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", p.year ?? 2000, p.month ?? 1, p.day ?? 1)
    }

    /// "YYYY-MM-DD" → noon that day in the household's zone (noon, so no
    /// timezone shift can tip it into a neighbouring day).
    func date(ymd: String?) -> Date? {
        guard let parts = ymd?.split(separator: "-").compactMap({ Int($0) }), parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))
    }
}

/// A recurrence as the web's RecurrencePicker holds it.
struct Schedule: Equatable {
    var freq = "monthly"
    var interval = 1
    /// ISO weekdays, 1 = Monday.
    var weekDays: Set<Int> = []
    var monthDay = 1
    var start = Date.now

    init() {}

    init(freq: String, interval: Int, byDay: [Int], monthDay: Int?, start: Date?) {
        self.freq = freq
        self.interval = max(1, interval)
        self.weekDays = Set(byDay)
        self.start = start ?? .now
        self.monthDay = monthDay ?? 1
    }

    /// The fields the web form posts.
    func fields(_ me: Me) -> [String: FormValue] {
        var f: [String: FormValue] = [
            "freq": .one(freq), "interval": .one(String(interval)), "startDate": .one(me.ymd(start))
        ]
        if freq == "weekly", !weekDays.isEmpty { f["weekDay"] = .many(weekDays.sorted().map(String.init)) }
        if freq == "monthly" || freq == "yearly" { f["monthDay"] = .one(String(monthDay)) }
        return f
    }

    /// The server's `describeRecurrence`, word for word, so the preview reads
    /// exactly as the saved rule will.
    func describe(_ me: Me) -> String {
        let every = { (unit: String) in interval == 1 ? "Every \(unit)" : "Every \(interval) \(unit)s" }
        let names = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
        switch freq {
        case "daily":
            return every("day")
        case "weekly":
            let days = weekDays.isEmpty ? [Schedule.isoWeekday(start, me)] : weekDays.sorted()
            return "\(every("week")) on \(days.map { names[$0 - 1] }.joined(separator: " and "))"
        case "yearly":
            let month = me.calendar.component(.month, from: start)
            let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
            return "\(every("year")) on \(months[month - 1]) \(monthDay == -1 ? "(last day)" : String(monthDay))"
        default:
            return "\(every("month")) on the \(monthDay == -1 ? "last day" : IncomeSheet.ordinal(monthDay))"
        }
    }

    static func isoWeekday(_ date: Date, _ me: Me) -> Int {
        let w = me.calendar.component(.weekday, from: date) // 1 = Sunday
        return w == 1 ? 7 : w - 1
    }

    /// About how often it comes round in a year.
    var timesAYear: Double {
        let n = Double(max(1, interval))
        return switch freq {
        case "daily": 365 / n
        case "weekly": 52 * Double(max(1, weekDays.count)) / n
        case "yearly": 1 / n
        default: 12 / n
        }
    }
}

/// Repeats, every N, on which days, starting when — only the parts the
/// chosen cadence uses are on screen, as on the web.
struct ScheduleEditor: View {
    @Binding var schedule: Schedule
    let me: Me
    var startLabel = "Starting"

    private static let freqs = [("daily", "Daily"), ("weekly", "Weekly"), ("monthly", "Monthly"), ("yearly", "Yearly")]
    private var unit: String {
        ["daily": "day", "weekly": "week", "monthly": "month", "yearly": "year"][schedule.freq] ?? "month"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Overline(text: "Repeats").padding(.bottom, 10)
            Picker("Repeats", selection: $schedule.freq) {
                ForEach(Self.freqs, id: \.0) { Text($0.1).tag($0.0) }
            }
            .pickerStyle(.segmented)

            Rule().padding(.top, 16)
            Stepper(value: $schedule.interval, in: 1...52) {
                HStack {
                    Text("Every").foregroundStyle(Palette.ink3)
                    Spacer()
                    Text(schedule.interval == 1 ? unit : "\(schedule.interval) \(unit)s")
                        .foregroundStyle(Palette.ink)
                        .monospacedDigit()
                }
            }
            .font(Typeface.body(17))
            .padding(.vertical, 8)
            Rule()

            if schedule.freq == "weekly" {
                weekdays.padding(.vertical, 12)
                Rule()
            }

            HStack {
                Text(startLabel).foregroundStyle(Palette.ink3)
                Spacer()
                DatePicker(startLabel, selection: $schedule.start, displayedComponents: .date).labelsHidden()
            }
            .font(Typeface.body(17))
            .padding(.vertical, 8)
            Rule()

            if schedule.freq == "monthly" || schedule.freq == "yearly" {
                HStack {
                    Text(schedule.freq == "yearly" ? "Day of the starting month" : "Day of month")
                        .foregroundStyle(Palette.ink3)
                    Spacer()
                    Picker("Day", selection: $schedule.monthDay) {
                        ForEach(1...31, id: \.self) { Text(IncomeSheet.ordinal($0)).tag($0) }
                        Text("Last day").tag(-1)
                    }
                    .tint(Palette.ink)
                }
                .font(Typeface.body(17))
                .padding(.vertical, 6)
                Rule()
            }

            SummaryNote(text: schedule.describe(me)).padding(.top, 16)
        }
        .sensoryFeedback(.selection, trigger: schedule.freq)
        .onChange(of: schedule.start) { old, new in
            // The day follows the start date until it's set by hand.
            if schedule.monthDay == me.calendar.component(.day, from: old) {
                schedule.monthDay = me.calendar.component(.day, from: new)
            }
        }
    }

    private var weekdays: some View {
        let names = ["M", "T", "W", "T", "F", "S", "S"]
        let full = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"]
        return HStack(spacing: 6) {
            ForEach(1...7, id: \.self) { d in
                let on = schedule.weekDays.contains(d)
                Button {
                    if on { schedule.weekDays.remove(d) } else { schedule.weekDays.insert(d) }
                } label: {
                    Text(names[d - 1])
                        .font(Typeface.body(15, on ? .semibold : .regular))
                        .foregroundStyle(on ? Palette.paper : Palette.ink)
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .background(Circle().fill(on ? Palette.ink : Palette.surface2))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(full[d - 1])
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .sensoryFeedback(.selection, trigger: schedule.weekDays)
    }
}

/// What a form will do, said in words, on a faint wash of the accent.
struct SummaryNote: View {
    let text: String
    @Environment(\.ledgerAccent) private var accent

    var body: some View {
        Text(text)
            .font(Typeface.body(14))
            .foregroundStyle(Palette.ink)
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(accent.opacity(0.1)))
            .animation(.easeOut(duration: 0.15), value: text)
    }
}

/// How an amount is typed on every form: centred, the sign small beside it. The
/// form passes the field itself, with its own focus on it.
struct AmountEntry<Field: View>: View {
    @Binding var amount: String
    let currency: String
    var prefix = ""
    var color: Color = Palette.ink
    @ViewBuilder var field: Field

    private var symbol: String {
        Format.money(0, currency).filter { !$0.isNumber && $0 != "." && $0 != "," && !$0.isWhitespace }
    }

    var body: some View {
        // The longer the figure, the smaller it's written, so it stays on the page.
        let size: CGFloat = amount.count <= 7 ? 56 : amount.count <= 9 ? 42 : 30
        // Set once at full size and scaled: a field being typed in ignores a new
        // font until the keyboard leaves, and cuts off the front of the figure.
        line(size).hidden().accessibilityHidden(true)
            .overlay {
                line(56, field: true)
                    .fixedSize()
                    .scaleEffect(size / 56)
            }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .onChange(of: amount) { _, v in
            let clean = NewPurchaseSheet.sanitize(v)
            if clean != v { amount = clean }
        }
    }

    private func line(_ size: CGFloat, field live: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: size / 14) {
            Text(prefix + symbol)
                .font(Typeface.display(size * 0.6))
                .foregroundStyle(color == Palette.ink ? Palette.ink3 : color)
                .fixedSize()
                .accessibilityHidden(true)
            // The text sets the width: a field alone keeps room for its placeholder.
            Text(amount.isEmpty ? "0.00" : amount)
                .font(Typeface.display(size))
                .monospacedDigit()
                .lineLimit(1)
                .fixedSize()
                .hidden()
                .accessibilityHidden(true)
                .overlay(alignment: .leading) {
                    if live {
                        field
                            .font(Typeface.display(size))
                            .monospacedDigit()
                            .foregroundStyle(color)
                            .keyboardType(.decimalPad)
                            .accessibilityLabel("Amount")
                            .padding(.trailing, -12)
                    }
                }
        }
    }
}

/// The big amount at the top of a form with one field to focus.
struct MoneyField: View {
    @Binding var amount: String
    let currency: String
    var prefix = ""
    var color: Color = Palette.ink
    var focus: FocusState<Bool>.Binding

    var body: some View {
        AmountEntry(amount: $amount, currency: currency, prefix: prefix, color: color) {
            TextField("0.00", text: $amount).focused(focus)
        }
        .onTapGesture { focus.wrappedValue = true }
    }

    static func decimal(_ minor: Int, _ currency: String) -> String {
        let f = NumberFormatter()
        f.numberStyle = .currency
        f.currencyCode = currency
        let digits = f.maximumFractionDigits
        let plain = NumberFormatter()
        plain.numberStyle = .decimal
        plain.usesGroupingSeparator = false
        plain.minimumFractionDigits = digits
        plain.maximumFractionDigits = digits
        plain.decimalSeparator = "."
        return plain.string(from: (Decimal(minor) / pow(10, digits)) as NSDecimalNumber) ?? ""
    }

    /// What's typed, in minor units; 0 while it isn't an amount.
    static func minor(_ s: String, _ currency: String) -> Int {
        guard let d = Decimal(string: s) else { return 0 }
        return NSDecimalNumber(decimal: d * pow(10, NewPurchaseSheet.fractionDigits(currency))).intValue
    }

    static func isPositive(_ s: String) -> Bool { (Decimal(string: s) ?? 0) > 0 }
}

/// The thing a form is making, above its amount: a pail, a stack, a logo.
struct FormArt<Art: View>: View {
    @ViewBuilder var art: Art

    var body: some View {
        art
            .frame(height: 104)
            .frame(maxWidth: .infinity)
            .accessibilityHidden(true)
    }
}

/// A text line with a hairline under it.
struct LineField: View {
    let placeholder: String
    @Binding var text: String
    var large = false
    /// Under a form's art and amount, which are centred.
    var centered = false

    var body: some View {
        VStack(spacing: 0) {
            TextField(placeholder, text: $text)
                .multilineTextAlignment(centered ? .center : .leading)
                .font(Typeface.body(large ? 22 : 17, large ? .medium : .regular))
                .foregroundStyle(Palette.ink)
                .submitLabel(.done)
                .padding(.vertical, 14)
            Rule()
        }
    }
}

/// A switch with a line underneath that says what it does right now.
struct HintToggle: View {
    let title: String
    let hint: String
    @Binding var isOn: Bool
    @Environment(\.ledgerAccent) private var accent

    var body: some View {
        VStack(spacing: 0) {
            Toggle(isOn: $isOn) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(Palette.ink)
                    Text(hint)
                        .font(Typeface.body(13))
                        .foregroundStyle(Palette.ink3)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .font(Typeface.body(17))
            .tint(accent)
            .padding(.vertical, 10)
            Rule()
        }
    }
}

/// The web's ten accents, the colours a bucket can wear.
struct ColorSwatches: View {
    @Binding var hex: String?

    static let accents = ["#C9700A", "#FF375F", "#0D9E3A", "#0A84FF", "#BF5AF2",
                          "#FF453A", "#1795A9", "#A0860C", "#B4472B", "#6E6A61"]
    static let names = ["Tangerine", "Magenta", "Evergreen", "Azure", "Lilac",
                        "Crimson", "Cerulean", "Peanut", "Cinnamon", "Graphite"]

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 5), spacing: 12) {
            ForEach(Array(Self.accents.enumerated()), id: \.offset) { i, c in
                let on = hex?.uppercased() == c
                Button {
                    hex = on ? nil : c
                } label: {
                    Circle()
                        .fill(Palette.accent(hex: c))
                        .frame(width: 34, height: 34)
                        .overlay {
                            if on { Image(systemName: "checkmark").font(.system(size: 14, weight: .bold)).foregroundStyle(.white) }
                        }
                        .padding(3)
                        .overlay(Circle().strokeBorder(on ? Palette.ink : .clear, lineWidth: 2))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Self.names[i])
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .sensoryFeedback(.selection, trigger: hex)
    }
}

/// The submit pill every form ends on.
struct SubmitButton: View {
    let title: String
    let busy: Bool
    let enabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                if busy { ProgressView().tint(Palette.paper) }
                Text(title)
            }
        }
        .buttonStyle(InkButtonStyle())
        .disabled(busy || !enabled)
        .opacity(enabled ? 1 : 0.5)
    }
}
