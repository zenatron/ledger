import SwiftUI

// Settings screens for the workspace: members, categories, the security log,
// and appearance. Each reads and writes the web page's own data.

// MARK: members

struct MembersScreen: View {
    @Environment(Session.self) private var session
    @Environment(\.ledgerAccent) private var accent
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var page: MembersPage?
    @State private var errorText: String?
    @State private var inviting = false
    @State private var newCode: String?
    @State private var editing: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                if let p = page {
                    VStack(alignment: .leading, spacing: 12) {
                        SectionHeader(title: "People", count: p.members.count)
                        badges(p)
                        if p.isOwner {
                            Text("Tap a badge to change their role, their access, or what needs approval.")
                                .font(Typeface.body(13))
                                .foregroundStyle(Palette.ink3)
                                .padding(.horizontal, 4)
                        }
                    }
                    if p.isOwner { invites(p) }
                } else if let errorText {
                    Text(errorText).font(Typeface.body(16)).foregroundStyle(Palette.ink3)
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 60)
                }
            }
            .padding(20)
        }
        .paperBackground()
        .navigationTitle("Members")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: Binding(get: { editing.map { IdBox(id: $0) } }, set: { editing = $0?.id })) { box in
            MemberEditSheet(memberId: box.id, currency: page?.currency ?? "USD") { Task { await load() } }
        }
        .task { await load() }
        .refreshable { await load() }
    }

    /// Everyone's badge, two to a row, or one when the type is very large.
    private func badges(_ p: MembersPage) -> some View {
        let across = textSize.isAccessibilitySize ? 1 : 2
        return Grid(horizontalSpacing: 12, verticalSpacing: 14) {
            ForEach(Array(stride(from: 0, to: p.members.count, by: across)), id: \.self) { i in
                GridRow {
                    ForEach(p.members[i..<min(i + across, p.members.count)]) { m in
                        Button { editing = m.id } label: { badge(m, p) }
                            .buttonStyle(LiftStyle())
                            .disabled(!p.isOwner)
                    }
                    // An odd one out keeps its width.
                    if across == 2 && i + 1 == p.members.count { Color.clear.gridCellUnsizedAxes([.horizontal, .vertical]) }
                }
            }
        }
    }

    private func badge(_ m: MembersPage.Member, _ p: MembersPage) -> some View {
        let owner = m.role == "owner"
        let off = m.status != "active"
        return NameBadge(name: m.displayName + (m.id == p.viewerMemberId ? " (you)" : ""),
                         role: m.role.capitalized, band: owner ? accent : Palette.ink2) {
            Text(policy(m, p.currency))
                .font(Typeface.body(15, .medium))
                .foregroundStyle(Palette.ink)
            if let a = m.allowance {
                Text("Allowance: \(Format.money(a.amountMinor, p.currency)) · \(a.cadence.lowercased()) · \(Format.money(a.balanceMinor, p.currency)) left")
                    .font(Typeface.body(13))
                    .monospacedDigit()
                    .foregroundStyle(Palette.ink3)
            }
            if off { RubberStamp(text: m.status == "disabled" ? "Access off" : m.status.capitalized) }
        }
    }

    private func policy(_ m: MembersPage.Member, _ currency: String) -> String {
        switch m.policyMode {
        case "none": "No approval needed"
        case "always": "Always needs approval"
        default: "Approval above \(Format.money(m.thresholdMinor ?? 0, currency))"
        }
    }

    private func invites(_ p: MembersPage) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Invites", count: p.invites.isEmpty ? nil : p.invites.count) {
                Button {
                    Task { await invite() }
                } label: {
                    if inviting { ProgressView() } else {
                        Label("New code", systemImage: "plus").font(Typeface.body(15, .medium)).foregroundStyle(accent)
                    }
                }
                .buttonStyle(.plain)
                .frame(minHeight: 44)
                .padding(.trailing, p.invites.isEmpty ? 0 : 8)
            }
            if p.invites.isEmpty {
                Text("No open invites. Make a code to add someone; they enter it when they sign in.")
                    .font(Typeface.body(14))
                    .foregroundStyle(Palette.ink3)
                    .padding(.horizontal, 4)
            } else {
                ForEach(p.invites, id: \.code) { i in
                    InviteTicket(code: i.code, household: session.me?.workspace.name,
                                 expires: i.expiresAt, fresh: i.code == newCode)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
        }
        .animation(still ? nil : .easeOut(duration: 0.3), value: p.invites.map(\.code))
    }

    private func load() async {
        guard let api = session.api else { return }
        do {
            page = try await api.get("members")
            errorText = nil
        } catch {
            session.handle(error)
            errorText = error.localizedDescription
        }
    }

    private func invite() async {
        guard let api = session.api else { return }
        inviting = true
        defer { inviting = false }
        do {
            let made: MembersPage.Invite = try await api.post("members", body: ["action": "invite"])
            newCode = made.code
            Haptics.success()
            await load()
        } catch {
            session.handle(error)
            errorText = error.localizedDescription
        }
    }
}

nonisolated struct MembersPage: Decodable, Sendable {
    struct Allowance: Decodable, Sendable {
        let name: String
        let amountMinor: Int
        let balanceMinor: Int
        let cadence: String
    }
    struct Member: Decodable, Sendable, Identifiable {
        let id: String
        let displayName: String
        let role: String
        let status: String
        let policyMode: String
        let thresholdMinor: Int?
        let allowance: Allowance?
    }
    struct Invite: Decodable, Sendable {
        let code: String
        let expiresAt: Date?
    }
    let currency: String
    let isOwner: Bool
    let viewerMemberId: String
    let members: [Member]
    let invites: [Invite]
}

// MARK: categories

struct CategoriesScreen: View {
    @Environment(Session.self) private var session
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.ledgerAccent) private var accent
    @State private var page: CategoriesPage?
    @State private var errorText: String?
    @State private var editing: CategoryEdit?
    @State private var removing: CategoriesPage.Category?

    struct CategoryEdit: Identifiable {
        let id = UUID()
        var category: CategoriesPage.Category?
        var name = ""
        var icon = ""
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if let p = page {
                    let most = max(1, (p.custom + p.builtIn).map(\.purchases).max() ?? 1)
                    VStack(alignment: .leading, spacing: 10) {
                        SectionHeader(title: "Custom", count: p.custom.count)
                        if p.custom.isEmpty {
                            Text("None yet. Add one to extend the category list everywhere.")
                                .font(Typeface.body(14))
                                .foregroundStyle(Palette.ink3)
                                .padding(.horizontal, 4)
                        } else {
                            dividers(p.custom, most: most, editable: p.isOwner)
                        }
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        SectionHeader(title: "Built-in", count: p.builtIn.count)
                        dividers(p.builtIn, most: most, editable: false)
                    }
                    Text("The thicker the stack, the more purchases are filed there.")
                        .font(Typeface.body(13))
                        .foregroundStyle(Palette.ink3)
                    if !p.isOwner {
                        Text("Only an owner can add or change categories.")
                            .font(Typeface.body(13))
                            .foregroundStyle(Palette.ink3)
                    }
                } else if let errorText {
                    Text(errorText).font(Typeface.body(16)).foregroundStyle(Palette.ink3)
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 60)
                }
                if let errorText, page != nil {
                    Text(errorText).font(Typeface.body(14)).foregroundStyle(Palette.deny)
                }
            }
            .padding(20)
        }
        .paperBackground()
        .navigationTitle("Categories")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if page?.isOwner == true {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { editing = CategoryEdit() } label: { Image(systemName: "plus") }
                        .accessibilityLabel("New category")
                }
            }
        }
        .task { await load() }
        .sheet(item: $editing) { e in
            let all = (page?.custom ?? []) + (page?.builtIn ?? [])
            CategorySheet(edit: e, most: max(1, all.map(\.purchases).max() ?? 1)) { name, icon in
                editing?.name = name
                editing?.icon = icon
                return await save()
            }
        }
        .confirmationDialog("Remove \(removing?.name ?? "this category")?",
                            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                            titleVisibility: .visible, presenting: removing) { c in
            Button("Remove", role: .destructive) { Task { await remove(c) } }
        } message: { c in
            Text(c.purchases > 0 ? "Its \(c.purchases) purchases stay, filed under no category." : "Nothing is filed under it.")
        }
    }

    private func dividers(_ list: [CategoriesPage.Category], most: Int, editable: Bool) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14, alignment: .bottom),
                                 count: textSize.isAccessibilitySize ? 1 : 2), spacing: 14) {
            ForEach(Array(list.enumerated()), id: \.element.id) { i, c in
                divider(c, tab: [.leading, .center, .trailing][i % 3], most: most, editable: editable)
            }
        }
    }

    private func divider(_ c: CategoriesPage.Category, tab: HorizontalAlignment, most: Int, editable: Bool) -> some View {
        CategoryDivider(icon: c.icon ?? "•", name: c.name,
                        count: c.purchases == 1 ? "1 purchase" : "\(c.purchases) purchases",
                        cards: CategoryDivider.cards(c.purchases, of: most),
                        tab: tab)
        .contextMenu {
            if editable {
                Button { editing = CategoryEdit(category: c, name: c.name, icon: c.icon ?? "") } label: {
                    Label("Edit", systemImage: "pencil")
                }
                Button(role: .destructive) { removing = c } label: { Label("Remove…", systemImage: "trash") }
            }
        }
        .onTapGesture { if editable { editing = CategoryEdit(category: c, name: c.name, icon: c.icon ?? "") } }
    }

    private func load() async {
        guard let api = session.api else { return }
        do {
            page = try await api.get("categories")
        } catch {
            session.handle(error)
            errorText = error.localizedDescription
        }
    }

    @discardableResult
    private func save() async -> String? {
        guard let e = editing, let api = session.api else { return nil }
        var fields = ["name": e.name.trimmingCharacters(in: .whitespaces), "icon": e.icon.trimmingCharacters(in: .whitespaces)]
        if let c = e.category { fields["id"] = c.id }
        do {
            try await api.act("categories", e.category == nil ? "create" : "update", fields)
            Haptics.success()
            errorText = nil
            editing = nil
            await load()
            await session.refreshMe() // the new purchase form's chips
            return nil
        } catch {
            session.handle(error)
            return error.localizedDescription
        }
    }

    private func remove(_ c: CategoriesPage.Category) async {
        guard let api = session.api else { return }
        do {
            try await api.act("categories", "remove", ["id": c.id])
            Haptics.warning()
            errorText = nil
            await load()
            await session.refreshMe()
        } catch {
            session.handle(error)
            errorText = error.localizedDescription
        }
    }
}

/// An index divider, with the cards filed behind it showing as its thickness.
private struct CategoryDivider: View {
    let icon: String
    let name: String
    let count: String
    let cards: Int
    var tab: HorizontalAlignment = .leading

    /// Up to nine cards, against the fullest category.
    static func cards(_ purchases: Int, of most: Int) -> Int {
        purchases == 0 ? 0 : max(1, Int((Double(purchases) / Double(most) * 9).rounded()))
    }

    /// "✈" alone draws as a flat black glyph; ask for the colour one.
    static func colour(_ icon: String) -> String {
        let u = icon.unicodeScalars
        guard u.count == 1, let s = u.first, s.properties.isEmoji, !s.properties.isEmojiPresentation, s.value > 0xFF else { return icon }
        return icon + "\u{FE0F}"
    }

    var body: some View {
        let face = RoundedRectangle(cornerRadius: 10, style: .continuous)
        VStack(alignment: tab, spacing: 0) {
            Text(Self.colour(icon))
                .font(.system(size: 22))
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .frame(minWidth: 24, minHeight: 27)
                .padding(.horizontal, 14)
                .padding(.top, 5)
                .background(UnevenRoundedRectangle(topLeadingRadius: 9, topTrailingRadius: 9).fill(Stock.manila))
                .padding(.horizontal, 8)
            VStack(spacing: 2) {
                Text(name).font(Typeface.body(17, .medium)).foregroundStyle(Stock.ink).lineLimit(2)
                Text(count).font(Typeface.body(13)).monospacedDigit().foregroundStyle(Stock.faint)
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, 8)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity)
            .background(face.fill(Stock.manila))
        }
        .background(alignment: .bottom) {
            ZStack(alignment: .bottom) {
                ForEach((0..<cards).reversed(), id: \.self) { k in
                    face.fill(Palette.dynamic(0xFBF6EA, 0xC9BFA9))
                        .overlay(face.strokeBorder(Color.black.opacity(0.22), lineWidth: 0.7))
                        .frame(height: 30)
                        .offset(y: CGFloat(k + 1) * 3.5)
                }
            }
            .accessibilityHidden(true)
        }
        .shadow(color: .black.opacity(0.1), radius: 4, y: 3)
        .padding(.bottom, CGFloat(cards) * 3.5)
        .contentShape(Rectangle())
    }
}

/// An emoji and a name: a new category, or a custom one renamed.
private struct CategorySheet: View {
    let edit: CategoriesScreen.CategoryEdit
    let most: Int
    /// Saves; returns the server's refusal, if any.
    let onSave: (String, String) async -> String?

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var icon = ""
    @State private var busy = false
    @State private var errorText: String?
    @FocusState private var focus: Bool

    private var filed: Int { edit.category?.purchases ?? 0 }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    // The divider being made, as it will sit in the drawer.
                    CategoryDivider(icon: icon, name: name.isEmpty ? "Name" : name,
                                    count: filed == 1 ? "1 purchase" : "\(filed) purchases",
                                    cards: CategoryDivider.cards(filed, of: most), tab: .center)
                        .frame(maxWidth: 220)
                        .frame(maxWidth: .infinity)
                        .padding(.bottom, 24)
                        .accessibilityHidden(true)
                    HStack(spacing: 14) {
                        TextField("🙂", text: $icon)
                            .font(.system(size: 30))
                            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                            .multilineTextAlignment(.center)
                            .frame(width: 60, height: 60)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.surface2))
                            .onChange(of: icon) { _, v in
                                let c = CategoryDivider.colour(String(v.suffix(1)))
                                // By scalars: "✈" and "✈️" compare as different strings but one character.
                                if c.unicodeScalars.count != v.unicodeScalars.count { icon = c }
                            }
                            .accessibilityLabel("Emoji")
                        LineField(placeholder: "Name", text: $name, large: true)
                            .focused($focus)
                            .onSubmit { Task { await save() } }
                    }
                    Text("It's available everywhere straight away: the new purchase form, budgets, Activity.")
                        .font(Typeface.body(13))
                        .foregroundStyle(Palette.ink3)
                        .padding(.top, 14)
                    if let errorText {
                        Text(errorText).font(Typeface.body(14)).foregroundStyle(Palette.deny).padding(.top, 12)
                    }
                }
                .padding(20)
            }
            .paperBackground()
            .navigationTitle(edit.category == nil ? "New category" : "Edit category")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(edit.category == nil ? "Add" : "Save") { Task { await save() } }
                        .buttonStyle(.glassProminent)
                        .disabled(busy || name.trimmingCharacters(in: .whitespaces).isEmpty || icon.isEmpty)
                }
            }
            .onAppear {
                name = edit.name
                icon = CategoryDivider.colour(edit.icon)
                focus = true
            }
        }
        .presentationDetents([.height(400), .large])
    }

    private func save() async {
        busy = true
        defer { busy = false }
        if let refusal = await onSave(name, icon) { errorText = refusal } else { dismiss() }
    }
}

nonisolated struct CategoriesPage: Decodable, Sendable {
    struct Category: Decodable, Sendable, Identifiable, Hashable {
        let id: String
        let name: String
        let icon: String?
        let purchases: Int
    }
    let builtIn: [Category]
    let custom: [Category]
    let isOwner: Bool
}

// MARK: appearance

/// The phone's own theme (system, light or dark), and, for owners, the
/// workspace accent everyone sees.
struct AppearanceScreen: View {
    let me: Me
    @Environment(Session.self) private var session
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.dynamicTypeSize) private var textSize
    @AppStorage(AppTheme.key) private var theme = AppTheme.system.rawValue
    @State private var accentHex: String?
    @State private var errorText: String?

    private var chosen: String { (accentHex ?? me.workspace.accent).uppercased() }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                lamp
                Picker("Theme", selection: $theme) {
                    ForEach(AppTheme.allCases, id: \.rawValue) { Text($0.label).tag($0.rawValue) }
                }
                .pickerStyle(.segmented)
                Text("This phone only. Ledger follows the system unless you choose.")
                    .font(Typeface.body(13))
                    .foregroundStyle(Palette.ink3)
                    .padding(.top, 8)

                Overline(text: "Workspace accent").padding(.top, 32).padding(.bottom, 12)
                if me.member.role == "owner" {
                    tins
                    Text("Everyone in \(me.workspace.name) sees it, on the web and here.")
                        .font(Typeface.body(13))
                        .foregroundStyle(Palette.ink3)
                        .padding(.top, 12)
                } else {
                    Text("Only an owner can change the accent.").font(Typeface.body(14)).foregroundStyle(Palette.ink3)
                }
                if let errorText {
                    Text(errorText).font(Typeface.body(14)).foregroundStyle(Palette.deny).padding(.top, 12)
                }
            }
            .padding(20)
        }
        .paperBackground()
        .navigationTitle("Appearance")
        .navigationBarTitleDisplayMode(.inline)
        .sensoryFeedback(.selection, trigger: theme)
        .sensoryFeedback(.selection, trigger: accentHex)
    }

    /// Lit by day, out by night: it follows what the screen is actually doing.
    /// A tap pulls its chain.
    private var lamp: some View {
        let lit = scheme == .light
        return ZStack {
            // The pool of light it throws.
            Ellipse()
                .fill(RadialGradient(colors: [Color(red: 1, green: 0.76, blue: 0.3).opacity(0.55), .clear],
                                     center: .center, startRadius: 0, endRadius: 130))
                .frame(width: 300, height: 130)
                .offset(y: 54)
                .opacity(lit ? 1 : 0)
            Image(lit ? "set-lamp-on" : "set-lamp-off")
                .resizable()
                .scaledToFit()
                .frame(width: 210, height: 210)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 200)
        .padding(.bottom, 8)
        .contentShape(Rectangle())
        .onTapGesture { theme = (lit ? AppTheme.dark : .light).rawValue }
        .animation(still ? nil : .easeOut(duration: 0.2), value: lit)
        .accessibilityHidden(true)
    }

    /// The accents as tins of paint; the brush lies across the one in use.
    private var tins: some View {
        let across = textSize.isAccessibilitySize ? 3 : 5
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: across), spacing: 8) {
            ForEach(Array(ColorSwatches.accents.enumerated()), id: \.offset) { i, c in
                let on = chosen == c
                Button {
                    guard !on else { return }
                    accentHex = c
                    Task { await setAccent(c) }
                } label: {
                    VStack(spacing: 0) {
                        Image("set-tin-\(c.dropFirst())\(on ? "-on" : "")")
                            .resizable()
                            .scaledToFit()
                            .frame(height: 64)
                        Text(ColorSwatches.names[i])
                            .font(Typeface.body(11, on ? .bold : .regular, relativeTo: .caption2))
                            .foregroundStyle(on ? Palette.ink : Palette.ink3)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(on ? Palette.surfaceHi : .clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(LiftStyle())
                .accessibilityLabel(ColorSwatches.names[i])
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }

    private func setAccent(_ hex: String) async {
        guard let api = session.api else { return }
        do {
            try await api.act("appearance", "accent", ["accentColor": hex])
            errorText = nil
            await session.refreshMe()
        } catch {
            session.handle(error)
            errorText = error.localizedDescription
            accentHex = nil
        }
    }
}

enum AppTheme: String, CaseIterable {
    case system, light, dark
    static let key = "appTheme"

    var label: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    var scheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

/// A string id as a sheet item.
struct IdBox: Identifiable, Hashable {
    let id: String
}
