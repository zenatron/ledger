import SwiftUI

/// Money set aside, as buckets on a shelf, each holding as many coins as it
/// has got towards its goal. Allowances stand beside them: a bucket with a person's
/// name on it.
struct BucketShelf: View {
    let plan: BucketsPlan
    let onAdd: () -> Void
    let onAddAllowance: () -> Void
    let onEdit: (Bucket) -> Void
    let onAllowance: (Bucket) -> Void
    let onMove: (Bucket) -> Void
    let onAct: (_ action: String, Bucket) -> Void
    let onArchive: (Bucket) -> Void
    let onRestore: (BucketsPlan.ArchivedBucket) -> Void

    @Environment(\.ledgerAccent) private var accent
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var showArchived = false

    private var archived: [BucketsPlan.ArchivedBucket] { plan.archived ?? [] }

    var body: some View {
        let ordered = plan.buckets.filter { !$0.isAllowance } + plan.buckets.filter(\.isAllowance)
        // A bucket at its goal stops being topped up, whatever its schedule says.
        let monthly = plan.buckets.filter { b in b.status == "active" && b.goalCapMinor.map { $0 <= 0 || b.balanceMinor < $0 } ?? true }
            .reduce(0) { $0 + $1.monthlyMinor }
        VStack(alignment: .leading, spacing: 0) {
            let empty = plan.buckets.isEmpty && archived.isEmpty && (plan.archivedMinor ?? 0) == 0
            HStack {
                SectionTitle("Buckets")
                Spacer()
                if plan.isOwner && !plan.withoutAllowance.isEmpty {
                    Menu {
                        Button(action: onAdd) { Label("Bucket", systemImage: "wallet.bifold") }
                        Button(action: onAddAllowance) { Label("Allowance", systemImage: "person.badge.plus") }
                    } label: { AddMark() }
                    .menuStyle(.button)
                    .addStyle("New bucket or allowance")
                } else if !empty {
                    Button(action: onAdd) { AddMark() }.addStyle("New bucket")
                }
            }
            if empty {
                EmptyCard(art: "pail-C9700A-0", title: "No buckets yet",
                          text: "Set money aside on a schedule for something specific, like a trip or an emergency fund.",
                          action: ("Add a Bucket", onAdd))
                    .padding(.top, 14)
            } else {
                Text("\(Text(Format.money(plan.onHandMinor, plan.currency)).fontWeight(.semibold).foregroundStyle(Palette.ink)) set aside\(monthly > 0 ? " · \(Format.money(monthly, plan.currency)) more a month" : "")")
                    .font(Typeface.body(16))
                    .monospacedDigit()
                    .foregroundStyle(Palette.ink3)
                    .padding(.top, 4)

                if !ordered.isEmpty {
                    let columns = Array(repeating: GridItem(.flexible(), spacing: 14, alignment: .top), count: typeSize.isAccessibilitySize ? 1 : 2)
                    LazyVGrid(columns: columns, spacing: 28) {
                        ForEach(ordered) { tile($0) }
                    }
                    .padding(.top, 18)
                }
                if !archived.isEmpty { putAway }
                if plan.lifetimeSavedMinor > plan.onHandMinor {
                    Text("\(Format.money(plan.lifetimeSavedMinor, plan.currency)) set aside over time.")
                        .font(Typeface.body(14, relativeTo: .subheadline))
                        .monospacedDigit()
                        .foregroundStyle(Palette.ink3)
                        .padding(.top, 14)
                }
            }
        }
    }

    private func color(of hex: String?) -> Color {
        hex.flatMap { UIColor(hexString: $0) }.map { Color($0) } ?? accent
    }

    private func tile(_ b: Bucket) -> some View {
        Button {
            if b.mine { onEdit(b) } else if b.isAllowance && plan.isOwner { onAllowance(b) }
        } label: {
            BucketTile(bucket: b, color: color(of: b.color), scope: b.isAllowance ? nil : plan.scopeLabel(b))
        }
        .buttonStyle(TilePressStyle())
        .contextMenu {
            if b.isAllowance && plan.isOwner && !b.mine {
                Button { onAllowance(b) } label: { Label("Change Allowance…", systemImage: "slider.horizontal.3") }
                Divider()
            }
            if b.mine {
                Button { onMove(b) } label: { Label("Move Money…", systemImage: "arrow.left.arrow.right") }
                Button { onEdit(b) } label: { Label("Edit", systemImage: "pencil") }
                if b.status == "paused" {
                    Button { onAct("resume", b) } label: { Label("Resume", systemImage: "play") }
                } else {
                    Button { onAct("pause", b) } label: { Label("Pause", systemImage: "pause") }
                }
                if !b.isAllowance {
                    Button(role: .destructive) { onArchive(b) } label: { Label("Archive…", systemImage: "archivebox") }
                }
                Divider()
            }
            Button {
                UIPasteboard.general.string = "\(b.name): \(Format.money(b.balanceMinor, b.currency))"
                Haptics.tap()
            } label: { Label("Copy Balance", systemImage: "doc.on.doc") }
        }
    }

    /// Archived buckets, put away rather than gone: their money still counts
    /// above, and each can come back (paused) by whoever owns it.
    private var putAway: some View {
        let held = plan.archivedMinor ?? 0
        return VStack(alignment: .leading, spacing: 0) {
            FoldRow(title: "\(archived.count) archived\(held != 0 ? " · holding \(Format.money(held, plan.currency))" : "")", open: $showArchived)
                .accessibilityLabel("Archived buckets, \(archived.count)")
            if showArchived {
                ForEach(archived) { a in
                    HStack(spacing: 14) {
                        CategoryTile(emoji: nil, symbol: "archivebox", size: 40, tint: color(of: a.color), symbolColor: color(of: a.color))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(a.name).font(Typeface.body(16)).foregroundStyle(Palette.ink2)
                            Text([a.mine ? nil : a.memberName.map { "\($0)'s" }, Format.money(a.balanceMinor, a.currency)]
                                .compactMap { $0 }.joined(separator: " · "))
                                .font(Typeface.body(14))
                                .monospacedDigit()
                                .foregroundStyle(Palette.ink3)
                        }
                        Spacer(minLength: 8)
                        if a.mine {
                            Button("Restore") { onRestore(a) }
                                .buttonStyle(.bordered)
                                .buttonBorderShape(.capsule)
                                .tint(accent)
                                .font(Typeface.body(14, .medium))
                        }
                    }
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
                    .contextMenu {
                        if a.mine {
                            Button { onRestore(a) } label: { Label("Restore", systemImage: "arrow.uturn.backward") }
                        }
                    }
                }
                Text("A restored bucket comes back paused. Resume it to start setting money aside again.")
                    .font(Typeface.body(13, relativeTo: .footnote))
                    .foregroundStyle(Palette.ink3)
                    .padding(.top, 4)
            }
        }
        .padding(.top, 20)
    }
}

/// One bucket: a clear pail in its own colour, holding more coins the closer
/// it is to its goal. An allowance is a piggy bank.
private struct BucketTile: View {
    let bucket: Bucket
    let color: Color
    let scope: String?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var paused: Bool { bucket.status == "paused" }

    var body: some View {
        VStack(spacing: 0) {
            object
                .frame(maxWidth: 172)
                .coinDrop(bucket.balanceMinor, mouth: bucket.isAllowance ? 0.25 : 0.45, after: 0.25)
                .overlay(alignment: .bottomTrailing) {
                    if bucket.balanceMinor < 0 { OverdrawnTag().padding(.bottom, 26).accessibilityHidden(true) }
                }
            HStack(spacing: 6) {
                if let icon = bucket.icon, !icon.isEmpty {
                    Text(icon.inColour).font(.system(size: 16)).accessibilityHidden(true)
                }
                Text(bucket.name)
                    .font(Typeface.body(16, .medium))
                    .foregroundStyle(paused ? Palette.ink3 : Palette.ink)
                    .lineLimit(2)
            }
            .padding(.top, 6)
            Text(Format.money(bucket.balanceMinor, bucket.currency))
                .font(Typeface.display(24, relativeTo: .title2))
                .monospacedDigit()
                .foregroundStyle(bucket.balanceMinor < 0 ? Palette.deny : paused ? Palette.ink3 : Palette.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .contentTransition(reduceMotion ? .identity : .numericText(value: Double(bucket.balanceMinor)))
                .padding(.top, 2)
            Group {
                if let progress { Text(progress).foregroundStyle(bucket.balanceMinor < 0 ? Palette.deny : Palette.ink3) }
                if let next { Text(next) }
                if let scope { Text(scope) }
            }
            .font(Typeface.body(14, relativeTo: .subheadline))
            .monospacedDigit()
            .foregroundStyle(Palette.ink3)
            .padding(.top, 1)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
    }

    /// A pail, or for an allowance a piggy bank. A paused pail has its lid on.
    @ViewBuilder
    private var object: some View {
        if bucket.isAllowance {
            PigImage(color: color, share: PigImage.share(held: bucket.balanceMinor, topUp: bucket.amountMinor))
                .saturation(paused ? 0.15 : 1)
                .opacity(paused ? 0.6 : 1)
        } else {
            PailImage(color: color, share: share)
                .overlay { if paused { Image("pail-lid").resizable().scaledToFit() } }
                .saturation(paused ? 0.35 : 1)
        }
    }

    /// How full to draw it. Without a goal there's no "full", so any money at
    /// all is the same modest heap.
    private var share: Double {
        guard bucket.balanceMinor > 0 else { return 0 }
        guard let goal = bucket.goalCapMinor, goal > 0 else { return 0.4 }
        return min(1, Double(bucket.balanceMinor) / Double(goal))
    }

    private var progress: String? {
        if bucket.balanceMinor < 0 { return "Overdrawn" }
        guard let goal = bucket.goalCapMinor, goal > 0 else { return nil }
        return bucket.balanceMinor >= goal ? "Full" : "of \(Format.whole(goal, bucket.currency, grouped: true))"
    }

    /// When it'll be full at this rate; without a goal, when it's next topped up.
    private var next: String? {
        if paused { return "Paused" }
        if let goal = bucket.goalCapMinor, goal > 0 {
            guard bucket.balanceMinor < goal else { return nil }
            if bucket.monthlyMinor > 0 {
                let months = Int((Double(goal - bucket.balanceMinor) / Double(bucket.monthlyMinor)).rounded(.up))
                if months <= 120, let date = Calendar.current.date(byAdding: .month, value: months, to: .now) {
                    return "Full by \(date.formatted(.dateTime.month(.abbreviated).year()))"
                }
            }
        }
        guard bucket.amountMinor > 0, let date = bucket.nextAccrualAt else { return nil }
        let day = date <= .now ? "now" : "on \(date.formatted(.dateTime.month(.abbreviated).day()))"
        return "+\(Format.money(bucket.amountMinor, bucket.currency)) \(day)"
    }
}

/// The rendered pail (`scripts/render/pails.py`) nearest to a colour and a level.
struct PailImage: View {
    let color: Color
    /// 0 is empty and 1 is full; both are drawn only when they're exactly true.
    let share: Double

    private static let levels = [10, 25, 40, 55, 70, 85]

    var body: some View {
        Image("pail-\(Self.tint(color))-\(Self.level(share))")
            .resizable()
            .scaledToFit()
            .accessibilityHidden(true)
    }

    static func level(_ share: Double) -> Int {
        if share <= 0 { return 0 }
        if share >= 1 { return 100 }
        return levels.min { abs(Double($0) - share * 100) < abs(Double($1) - share * 100) } ?? 40
    }

    /// Buckets keep any colour they were given; the pails come in the app's ten.
    static func tint(_ color: Color) -> String {
        let want = rgb(UIColor(color).resolvedColor(with: UITraitCollection(userInterfaceStyle: .light)))
        func distance(_ hex: String) -> CGFloat {
            guard let c = UIColor(hexString: hex) else { return .infinity }
            return zip(rgb(c), want).reduce(0) { $0 + ($1.0 - $1.1) * ($1.0 - $1.1) }
        }
        let nearest = ColorSwatches.accents.min { distance($0) < distance($1) } ?? "#C9700A"
        return String(nearest.dropFirst())
    }

    private static func rgb(_ c: UIColor) -> [CGFloat] {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0
        c.getRed(&r, green: &g, blue: &b, alpha: nil)
        return [r, g, b]
    }
}

private struct TilePressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            // The object is set down a little harder under a finger.
            .scaleEffect(configuration.isPressed ? 0.965 : 1, anchor: .bottom)
            .brightness(configuration.isPressed ? -0.02 : 0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
