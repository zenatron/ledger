import SwiftUI

/// Who paid for this window, and what it takes to make it fair.
struct PeopleSection: View {
    let activity: Activity
    @Binding var basis: String
    let onOpen: (Activity.MemberSlice) -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    /// Members have no colours, so the ribbon is told apart by ink alone.
    private static let shades = [
        Palette.ink, Palette.ink3, Palette.hairlineStrong, Palette.ink2, Palette.ink4, Palette.surfaceHi,
    ]

    private struct Person: Identifiable {
        let id: String
        let name: String
        let paidMinor: Int
        /// Nil for someone who only appears in the settlement: nothing to open.
        let member: Activity.MemberSlice?
        let share: Activity.Share?
        let shade: Color?
    }

    private var settlement: Activity.Settlement? {
        guard let both = activity.settlement else { return nil }
        return basis == "income" ? both.income : both.equal
    }

    private var spenders: [Activity.MemberSlice] {
        activity.members.filter { $0.totalMinor > 0 }
    }

    private var people: [Person] {
        let shares = settlement?.shares ?? []
        let split = spenders.count > 1
        var out = activity.members.map { m in
            Person(id: m.memberId, name: m.name, paidMinor: m.totalMinor, member: m,
                   share: shares.first { $0.memberId == m.memberId },
                   shade: split ? spenders.firstIndex(of: m).map { Self.shades[$0 % Self.shades.count] } : nil)
        }
        out += shares
            .filter { s in !activity.members.contains { $0.memberId == s.memberId } }
            .map { Person(id: $0.memberId, name: $0.name, paidMinor: $0.paidMinor, member: nil, share: $0, shade: nil) }
        return out
    }

    var body: some View {
        let rows = people
        // A list of one says nothing the total didn't.
        if activity.totalMinor > 0 && rows.count > 1 {
            VStack(alignment: .leading, spacing: 0) {
                header.padding(.bottom, 12)

                if spenders.count > 1 {
                    Ribbon(parts: spenders.enumerated().map { i, m in
                        Ribbon.Part(id: m.memberId, color: Self.shades[i % Self.shades.count], minor: m.totalMinor)
                    })
                    .padding(.bottom, 12)
                }

                Rule()
                ForEach(rows) { person in
                    if let member = person.member {
                        Button { onOpen(member) } label: { row(person, split: spenders.count > 1) }
                            .buttonStyle(RowPressStyle())
                            .accessibilityHint("Shows these purchases")
                    } else {
                        row(person, split: spenders.count > 1)
                    }
                    Rule()
                }

                if let settlement { outcome(settlement) }
            }
        }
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
        SectionTitle("Who paid")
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

    private func row(_ person: Person, split: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            if split {
                Circle()
                    .fill(person.shade ?? .clear)
                    .frame(width: 10, height: 10)
                    .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
                    .accessibilityHidden(true)
            }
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
        VStack(alignment: .leading, spacing: 8) {
            if s.transfers.isEmpty {
                Text("You're even.")
                    .font(Typeface.body(18, .semibold))
                    .foregroundStyle(Palette.ink)
            }
            ForEach(s.transfers) { t in
                let amount = Text(Format.money(t.amountMinor, activity.currency))
                    .font(Typeface.body(18, .semibold))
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
        .frame(maxWidth: .infinity, alignment: .leading)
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
