import SwiftUI

/// Who paid for this window, weighed on a balance, and what it takes to make it fair.
struct PeopleSection: View {
    let activity: Activity
    @Binding var basis: String
    let onOpen: (Activity.MemberSlice) -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    private struct Person: Identifiable {
        let id: String
        let name: String
        let paidMinor: Int
        /// Nil for someone who only appears in the settlement: nothing to open.
        let member: Activity.MemberSlice?
        let share: Activity.Share?
    }

    private var settlement: Activity.Settlement? {
        guard let both = activity.settlement else { return nil }
        return basis == "income" ? both.income : both.equal
    }

    private var people: [Person] {
        let shares = settlement?.shares ?? []
        var out = activity.members.map { m in
            Person(id: m.memberId, name: m.name, paidMinor: m.totalMinor, member: m,
                   share: shares.first { $0.memberId == m.memberId })
        }
        out += shares
            .filter { s in !activity.members.contains { $0.memberId == s.memberId } }
            .map { Person(id: $0.memberId, name: $0.name, paidMinor: $0.paidMinor, member: nil, share: $0) }
        return out
    }

    var body: some View {
        let rows = people
        // A list of one says nothing the total didn't.
        if activity.totalMinor > 0 && rows.count > 1 {
            VStack(alignment: .leading, spacing: 0) {
                header.padding(.bottom, 12)

                if let settlement {
                    scale(settlement)
                    outcome(settlement).padding(.bottom, 16)
                }

                Rule()
                ForEach(rows) { person in
                    if let member = person.member {
                        Button { onOpen(member) } label: { row(person) }
                            .buttonStyle(RowPressStyle())
                            .accessibilityHint("Shows these purchases")
                    } else {
                        row(person)
                    }
                    Rule()
                }
            }
        }
    }

    /// Each pan is weighed against its own fair share, so level means settled
    /// however many people stand on either side. Two people keep their own side
    /// from month to month; more are put under and over.
    private func scale(_ s: Activity.Settlement) -> some View {
        let settled = s.transfers.isEmpty
        let owing = settled ? [] : s.shares.filter { $0.owedMinor > 0 }
        let owed = settled ? [] : s.shares.filter { $0.owedMinor < 0 }
        let couple = s.shares.count == 2 ? s.shares.sorted { $0.name < $1.name } : nil
        // Which way round: false when the one who paid more stands on the left.
        let right = couple.map { $0[1].owedMinor <= 0 } ?? true
        func paidOfFair(_ shares: [Activity.Share]) -> Double {
            let fair = shares.reduce(0) { $0 + $1.fairShareMinor }
            return fair > 0 ? Double(shares.reduce(0) { $0 + $1.paidMinor }) / Double(fair) : 1
        }
        let light = paidOfFair(owing)
        // Six coins is a fair share.
        let fewer = settled ? 6 : min(9, max(0, Int((6 * light).rounded())))
        let more = settled ? 6 : min(10, max(fewer + 1, Int((6 * paidOfFair(owed)).rounded())))
        let under = (names(owing), "under their share", Palette.pending)
        let over = (names(owed), "over their share", Palette.approve)
        let sides = couple.map { two in
            two.map { p in
                (p.name, settled ? "even" : p.owedMinor > 0 ? under.1 : over.1,
                 settled ? Palette.ink3 : p.owedMinor > 0 ? under.2 : over.2)
            }
        } ?? (settled ? [] : [under, over])
        return VStack(spacing: 4) {
            BalanceScale(lean: settled ? 0 : (1 - light) * (right ? 1 : -1),
                         leftCoins: right ? fewer : more, rightCoins: right ? more : fewer)
                .frame(maxWidth: 440)
            if !sides.isEmpty {
                HStack(alignment: .top, spacing: 16) {
                    ForEach(sides, id: \.0) { pan($0.0, $0.1, $0.2) }
                }
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(settled ? "Balance scale, level"
            : "Balance scale. \(under.0) paid less than their share, \(over.0) paid more.")
    }

    /// First names where there are a few; a crowd is counted. The rows below
    /// name everyone in full.
    private func names(_ shares: [Activity.Share]) -> String {
        if shares.count > 3 { return "\(shares.count) people" }
        if shares.count == 1 { return shares[0].name }
        return shares.map { $0.name.split(separator: " ").first.map(String.init) ?? $0.name }.formatted(.list(type: .and))
    }

    private func pan(_ names: String, _ what: String, _ color: Color) -> some View {
        VStack(spacing: 1) {
            Text(names)
                .font(Typeface.body(15, .semibold))
                .foregroundStyle(Palette.ink)
            Text(what)
                .font(Typeface.body(13, .medium, relativeTo: .footnote))
                .foregroundStyle(color)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
    }

    private var header: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                title.lineLimit(1)
                Spacer(minLength: 0)
                if settlement != nil { basisMenu }
            }
            VStack(alignment: .leading, spacing: 8) {
                title
                if settlement != nil { basisMenu }
            }
        }
    }

    private var title: some View {
        SectionTitle(settlement == nil ? "Who paid" : "Settle up")
    }

    private var basisLabel: String { basis == "income" ? "Split by income" : "Split evenly" }

    private var basisMenu: some View {
        Menu {
            Picker("Fair share basis", selection: $basis.animation(.snappy(duration: 0.24))) {
                Text("Split evenly").tag("equal")
                Text("Split by income").tag("income")
            }
        } label: {
            GlassMenuLabel(basisLabel)
        }
        .buttonStyle(.glass)
        .accessibilityLabel("Fair share basis, \(basisLabel)")
    }

    private func row(_ person: Person) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                if typeSize.isAccessibilitySize {
                    stackedName(person)
                } else {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline, spacing: 0) {
                            name(person).lineLimit(1)
                            Spacer(minLength: 12)
                            paid(person)
                        }
                        stackedName(person)
                    }
                }
                if let share = person.share { detail(person, share) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // Kept on every row so the amounts line up.
            Chevron()
                .opacity(person.member == nil ? 0 : 1)
                .accessibilityHidden(true)
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 2)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func stackedName(_ person: Person) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            name(person)
            paid(person).minimumScaleFactor(0.5)
        }
    }

    private func name(_ person: Person) -> some View {
        Text(person.name)
            .font(Typeface.body(16))
            .foregroundStyle(Palette.ink)
    }

    private func paid(_ person: Person) -> some View {
        Text(Format.money(person.paidMinor, activity.currency))
            .font(Typeface.body(16, .medium))
            .monospacedDigit()
            .foregroundStyle(Palette.ink)
            .lineLimit(1)
            .contentTransition(.numericText(value: Double(person.paidMinor)))
    }

    private func detail(_ person: Person, _ share: Activity.Share) -> some View {
        // Only shared spending is settled, which can be less than all they paid.
        let shared = share.paidMinor == person.paidMinor
            ? "" : "Paid \(Format.money(share.paidMinor, activity.currency)) shared · "
        let standing: (String, Color) =
            share.owedMinor > 0 ? ("owes \(Format.money(share.owedMinor, activity.currency))", Palette.pending)
            : share.owedMinor < 0 ? ("is owed \(Format.money(-share.owedMinor, activity.currency))", Palette.approve)
            : ("even", Palette.ink3)
        return Text("\(shared)Fair share \(Format.money(share.fairShareMinor, activity.currency)) · \(Text(standing.0).foregroundStyle(standing.1))")
            .font(Typeface.body(13, relativeTo: .footnote))
            .monospacedDigit()
            .foregroundStyle(Palette.ink3)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func outcome(_ s: Activity.Settlement) -> some View {
        VStack(spacing: 6) {
            if s.transfers.isEmpty {
                Text("You're even.")
                    .font(Typeface.display(22, relativeTo: .title2))
                    .foregroundStyle(Palette.ink)
            }
            ForEach(s.transfers) { t in
                let amount = Text(Format.money(t.amountMinor, activity.currency))
                    .font(Typeface.display(22, relativeTo: .title2))
                    .foregroundStyle(Palette.ink)
                Text("\(t.fromName) pays \(t.toName) \(amount)")
                    .font(Typeface.body(18))
                    .monospacedDigit()
                    .foregroundStyle(Palette.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(note(s))
                .font(Typeface.body(13, relativeTo: .footnote))
                .foregroundStyle(Palette.ink3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.top, 14)
    }

    private func note(_ s: Activity.Settlement) -> String {
        if basis == "income" && s.basis == "equal" {
            return "Nobody has income recorded, so this is split evenly."
        }
        let weighting = s.basis == "income" ? ", weighted by what each person earned" : ""
        return "Fair shares of this \(activity.meta.period)'s shared spending\(weighting)."
    }
}
