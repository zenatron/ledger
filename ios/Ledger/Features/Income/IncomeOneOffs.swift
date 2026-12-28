import SwiftUI

/// Income that isn't monthly: one-offs still to arrive, soonest first, then
/// what already came, newest first. Hold your own to edit or remove it.
struct IncomeOneOffs: View {
    let page: IncomePage
    let onEdit: (IncomeEntry) -> Void
    let onRemove: (IncomeEntry) -> Void

    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var showEarlier = false

    var body: some View {
        let oneOffs = page.entries.filter { !$0.recurring }
        let upcoming = oneOffs.filter { !$0.past }.sorted { ($0.receivedAt, $0.source) < ($1.receivedAt, $1.source) }
        let past = oneOffs.filter(\.past).sorted { ($1.receivedAt, $0.source) < ($0.receivedAt, $1.source) }
        let earlier = Array(past.dropFirst(3))

        if !oneOffs.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                SectionTitle("One-offs")
                if page.oneOffYearMinor > 0 {
                    Text("\(Text(Format.money(page.oneOffYearMinor, page.currency)).fontWeight(.semibold).foregroundStyle(Palette.ink)) in the last 12 months")
                        .font(Typeface.body(16))
                        .monospacedDigit()
                        .foregroundStyle(Palette.ink3)
                        .padding(.top, 4)
                }
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(upcoming) { row($0) }
                    ForEach(past.prefix(3)) { row($0) }
                    if !earlier.isEmpty {
                        FoldRow(title: "\(earlier.count) earlier \(earlier.count == 1 ? "one-off" : "one-offs")", open: $showEarlier)
                        if showEarlier {
                            ForEach(earlier) { row($0) }
                        }
                    }
                }
                .padding(.top, 10)
            }
            // The page's column is leading-aligned; the fold's rule should still span it.
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func row(_ e: IncomeEntry) -> some View {
        // Large type needs the whole width for the name, so the amount drops below it.
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3))
            : AnyLayout(HStackLayout(spacing: 8))
        return Button { if e.mine { onEdit(e) } } label: {
            HStack(spacing: 14) {
                // Sealed while it's on its way, open once it has come.
                Image(e.past ? "envelope-open" : "envelope-sealed")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 50, height: 50)
                    .accessibilityHidden(true)
                layout {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(e.source)
                            .font(Typeface.body(17, .medium))
                            .foregroundStyle(Palette.ink)
                        Text(detail(e))
                            .font(Typeface.body(15))
                            .foregroundStyle(Palette.ink3)
                    }
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    // Green is for money still on its way; what has arrived is just a fact.
                    Text("+" + Format.money(e.amountMinor, e.currency))
                        .font(Typeface.body(17, .semibold))
                        .monospacedDigit()
                        .foregroundStyle(e.past ? Palette.ink : Palette.approve)
                }
            }
            .padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
        .contextMenu {
            if e.mine {
                Button { onEdit(e) } label: { Label("Edit", systemImage: "pencil") }
                Button(role: .destructive) { onRemove(e) } label: { Label("Remove…", systemImage: "trash") }
                Divider()
            }
            Button {
                UIPasteboard.general.string = "\(e.source): \(Format.money(e.amountMinor, e.currency))"
                Haptics.tap()
            } label: { Label("Copy", systemImage: "doc.on.doc") }
        }
        .accessibilityHint(e.mine ? "Opens the entry to edit" : "")
    }

    private func detail(_ e: IncomeEntry) -> String {
        let name = e.memberName.split(separator: " ").first.map(String.init) ?? e.memberName
        // `due` words a bill, and money arriving today isn't "Due".
        let when = e.past ? Format.day(e.receivedAt)
            : Calendar.current.isDateInToday(e.receivedAt) ? "Today"
            : ChargeList.due(e.receivedAt)
        return "\(name) · \(when)"
    }
}
