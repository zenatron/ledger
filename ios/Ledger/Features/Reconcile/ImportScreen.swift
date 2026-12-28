import SwiftUI

/// One statement, line by line against the ledger: what looks like a match
/// (check it off), what matched nothing (find it, add it, or set it aside),
/// and what's accounted for. The web's review screen and its own actions.
struct ImportScreen: View {
    let me: Me
    let importId: String

    @Environment(Session.self) private var session
    @Environment(\.ledgerAccent) private var accent
    @State private var page: ImportPage?
    @State private var loadError: Error?
    @State private var errorText: String?
    @State private var finding: ImportPage.Line?
    @State private var adding: ImportPage.Line?
    @State private var logging: ImportPage.Line?
    @State private var changed = 0
    @State private var confirmDelete = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            LoadGate(value: page, error: loadError) { p in content(p) }
                .padding(20)
        }
        .paperBackground()
        .navigationTitle(page?.import.filename ?? "Statement")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .pullToRefresh { _ in await load() }
        .sensoryFeedback(.success, trigger: changed)
        .toolbar {
            if page?.import.synced == false {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(role: .destructive) { confirmDelete = true } label: { Image(systemName: "trash") }
                        .accessibilityLabel("Delete statement")
                }
            }
        }
        .confirmationDialog("Delete this statement?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { Task { await deleteImport() } }
        } message: {
            Text("The statement and its matches go. Purchases aren't touched.")
        }
        .sheet(item: $finding) { line in
            if let p = page {
                FindPurchaseSheet(line: line, page: p, importId: importId) { Task { await load() } }
            }
        }
        .sheet(item: $logging) { l in
            NewPurchaseSheet(me: me, describe: "\(Format.money(-l.amountMinor, l.currency)) at \(l.rawDescription) on \(Format.day(l.postedAt))") { _ in
                Push.shared.dataChanged()
            }
        }
        .sheet(item: $adding) { line in
            AddFromLineSheet(me: me, line: line, importId: importId) { Task { await load() } }
        }
    }

    /// Lines marked since the screen opened, so their pencil strokes are drawn on.
    @State private var fresh: Set<String> = []
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var still
    @Namespace private var desk

    private static let settled = ["confirmed", "ignored", "private"]

    @ViewBuilder
    private func content(_ p: ImportPage) -> some View {
        let open = p.lines.filter { !Self.settled.contains($0.matchState) }
        VStack(alignment: .leading, spacing: 22) {
            summary(p, open: open)
            if p.import.modelRead {
                Text("This statement was read from a picture. Check each amount against the statement before you rely on a match.")
                    .font(Typeface.body(14))
                    .foregroundStyle(Palette.pending)
            }
            if let errorText { Text(errorText).font(Typeface.body(14)).foregroundStyle(Palette.deny) }
            sheet(p, open: open)
        }
    }

    /// The one big figure: what the lines still unmarked add up to.
    private func summary(_ p: ImportPage, open: [ImportPage.Line]) -> some View {
        let total = p.lines.count
        let left = open.reduce(0) { $0 + abs($1.amountMinor) }
        return VStack(alignment: .leading, spacing: 4) {
            Overline(text: "Left to explain")
            SplitFigure(minor: left, currency: p.currency)
            Text(total == 0 ? "No lines on this statement."
                 : open.isEmpty ? "All \(total) \(total == 1 ? "line" : "lines") accounted for."
                 : "\(open.count) of \(total) \(total == 1 ? "line" : "lines") still to check.")
                .font(Typeface.body(15))
                .foregroundStyle(open.isEmpty ? Palette.approve : Palette.ink2)
            let incoming = open.reduce(0) { $0 + max(0, $1.amountMinor) }
            if incoming > 0 {
                Text("\(Format.money(incoming, p.currency)) of it is money coming in.")
                    .font(Typeface.body(13)).foregroundStyle(Palette.ink3)
            }
        }
        .padding(.horizontal, 4)
    }

    /// The statement itself, in the order the bank printed it.
    private func sheet(_ p: ImportPage, open: [ImportPage.Line]) -> some View {
        let next = open.first?.id
        // The pencil waits at the next line; with nothing left, or once stamped,
        // it's put down at the foot.
        let resting = p.import.closed ? nil : next
        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                Overline(text: "Statement")
                if let a = p.import.periodStart, let b = p.import.periodEnd {
                    Text("\(Format.day(a)) to \(Format.day(b))")
                        .font(Typeface.display(20))
                        .foregroundStyle(Palette.ink)
                }
                if p.import.synced {
                    Text("Synced from your bank").font(Typeface.body(13)).foregroundStyle(Palette.ink3)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            Rectangle().fill(Palette.ink).frame(height: 1.5).padding(.horizontal, 16)

            ForEach(p.lines) { l in
                if l.id == resting { pencil.padding(.top, 6) }
                lineRow(l, p)
                Rule().padding(.horizontal, 16)
            }
            VStack(spacing: 14) {
                if !p.import.synced {
                    ClosingStamp(closed: p.import.closed, clean: open.isEmpty)
                        .zIndex(1)
                    if p.import.closed {
                        Button("Reopen") { Task { await act("reopen", [:]) } }
                            .font(Typeface.body(15, .semibold))
                            .foregroundStyle(accent)
                            .frame(minHeight: 44)
                    } else if open.isEmpty {
                        Button("Mark reconciled") { Task { await act("close", [:]) } }
                            .buttonStyle(InkButtonStyle())
                    } else {
                        Button("Mark reconciled") { Task { await act("close", [:]) } }
                            .font(Typeface.body(15, .semibold))
                            .foregroundStyle(accent)
                            .frame(minHeight: 44)
                    }
                }
            }
            .padding(16)
            if resting == nil, !p.lines.isEmpty { pencil.padding(.bottom, 14) }
        }
        .paperSheet()
    }

    private var pencil: some View {
        RestingPencil()
            .matchedGeometryEffect(id: "pencil", in: desk)
            .padding(.trailing, 14)
    }

    private func lineRow(_ l: ImportPage.Line, _ p: ImportPage) -> some View {
        let mark: MarkBox.Mark = switch l.matchState {
        case "matched": .proposed
        case "confirmed": .ticked
        case "ignored": .struck
        case "private": .hidden
        default: .waiting
        }
        let settled = Self.settled.contains(l.matchState)
        let struck = l.matchState == "ignored"
        // Negative is money out, as the bank had it; shown without the sign.
        let amount: Text = Text((l.amountMinor > 0 ? "+" : "") + Format.money(abs(l.amountMinor), l.currency))
            .font(Typeface.body(16, .semibold)).monospacedDigit()
            .foregroundStyle(struck ? Palette.ink3 : l.amountMinor > 0 ? Palette.approve : Palette.ink)
        let big = typeSize.isAccessibilitySize
        return HStack(alignment: .top, spacing: 12) {
            MarkBox(mark: mark, fresh: fresh.contains(l.id))
                .id(l.matchState)
                .padding(.top, 2)
                .onTapGesture { if l.matchState == "matched" { Task { await act("confirm", ["lineId": .one(l.id)], line: l.id) } } }
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(l.rawDescription).font(Typeface.body(16)).foregroundStyle(struck ? Palette.ink3 : Palette.ink).lineLimit(big ? nil : 2)
                            .fixedSize(horizontal: false, vertical: true)
                            .struck(struck, fresh: fresh.contains(l.id))
                        Text(Format.day(l.postedAt)).font(Typeface.body(13)).foregroundStyle(Palette.ink3)
                        if big { amount.struck(struck, fresh: fresh.contains(l.id)) }
                    }
                    Spacer(minLength: 0)
                    if !big { amount.struck(struck, fresh: fresh.contains(l.id)) }
                }
                detail(l, p)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, settled ? 12 : 14)
    }

    @ViewBuilder
    private func detail(_ l: ImportPage.Line, _ p: ImportPage) -> some View {
        switch l.matchState {
        case "matched":
            if let pu = l.purchase { purchaseLine(pu, p.currency) }
            if let reason = l.matchReason, reason != "amount, date and description" {
                Text("Matched on \(reason)").font(Typeface.body(13)).foregroundStyle(Palette.pending)
            }
            FlowRow(spacing: 8, lineSpacing: 8) {
                actionButton("Check it off", filled: true) { Task { await act("confirm", ["lineId": .one(l.id)], line: l.id) } }
                actionButton("Not this one") { Task { await act("unlink", ["lineId": .one(l.id)]) } }
            }
        case "unmatched":
            if !l.suggestions.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Did you mean").font(Typeface.body(13)).foregroundStyle(Palette.ink3)
                    ForEach(l.suggestions.prefix(3)) { s in
                        Button {
                            Task {
                                let action = s.state == "completed" ? "link" : "settle"
                                await act(action, ["lineId": .one(l.id), "purchaseId": .one(s.id)], line: l.id)
                            }
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text([s.categoryIcon, s.itemName].compactMap { $0 }.joined(separator: " "))
                                        .font(Typeface.body(15)).foregroundStyle(Palette.ink)
                                    if s.state != "completed" { StateChip(text: "Not bought yet", color: Palette.pending, filled: true) }
                                }
                                Spacer()
                                Text(Format.money(s.amountMinor, p.currency)).font(Typeface.body(15)).monospacedDigit().foregroundStyle(Palette.ink)
                                Image(systemName: "link").foregroundStyle(accent)
                            }
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(RowPressStyle())
                    }
                }
            }
            FlowRow(spacing: 8, lineSpacing: 8) {
                actionButton("Find it") { finding = l }
                if l.amountMinor < 0 {
                    if p.import.modelRead {
                        // A transcribed figure is retyped by a person, never promoted by a tap.
                        actionButton("Log this") { logging = l }
                    } else {
                        actionButton("Add it") { adding = l }
                    }
                }
                actionButton("Not a purchase") { Task { await act("ignore", ["lineId": .one(l.id)], line: l.id) } }
            }
        case "confirmed":
            HStack(alignment: .firstTextBaseline) {
                if let pu = l.purchase { purchaseLine(pu, p.currency) } else { Text("Checked off").font(Typeface.body(13)).foregroundStyle(Palette.ink3) }
                quietButton("Undo") { Task { await act("unlink", ["lineId": .one(l.id)]) } }
            }
        case "ignored":
            HStack {
                Text("Set aside: not a purchase").font(Typeface.body(13)).foregroundStyle(Palette.ink3)
                Spacer()
                quietButton("Back in review") { Task { await act("unignore", ["lineId": .one(l.id)]) } }
            }
        default:
            Text("Accounted for, hidden from you").font(Typeface.body(13)).foregroundStyle(Palette.seal)
        }
    }

    private func purchaseLine(_ pu: ImportPage.Purchase, _ currency: String) -> some View {
        HStack(spacing: 6) {
            Text([pu.categoryIcon, pu.itemName].compactMap { $0 }.joined(separator: " "))
                .font(Typeface.body(14)).foregroundStyle(Palette.ink2)
            Spacer(minLength: 4)
            if let at = pu.completedAt { Text(Format.day(at)).font(Typeface.body(12)).foregroundStyle(Palette.ink3) }
        }
    }

    private func actionButton(_ title: String, filled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(Typeface.body(14, .semibold))
                .foregroundStyle(filled ? Palette.paper : Palette.ink)
                .padding(.horizontal, 14)
                .frame(minHeight: 36)
                .background(Capsule().fill(filled ? Palette.ink : .clear))
                .overlay(Capsule().strokeBorder(filled ? .clear : Palette.hairlineStrong))
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func quietButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(Typeface.body(14, .semibold)).foregroundStyle(accent)
                .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func load() async {
        guard let api = session.api else { return }
        do {
            let next: ImportPage = try await api.get("reconcile/\(importId)")
            // Animated so the pencil slides to where you're up to now.
            withAnimation(still || page == nil ? nil : .easeInOut(duration: 0.35)) { page = next }
            loadError = nil
        } catch {
            session.handle(error)
            loadError = error
        }
    }

    private func deleteImport() async {
        guard let api = session.api else { return }
        do {
            try await api.page("reconcile", "delete", fields: ["importId": .one(importId)])
            Haptics.warning()
            dismiss()
        } catch {
            session.handle(error)
            errorText = error.localizedDescription
        }
    }

    private func act(_ action: String, _ fields: [String: FormValue], line: String? = nil) async {
        guard let api = session.api else { return }
        if let line { fresh.insert(line) }
        do {
            try await api.page("reconcile/\(importId)", action, fields: fields)
            errorText = nil
            changed += 1
            await load()
            Push.shared.dataChanged()
        } catch {
            session.handle(error)
            errorText = error.localizedDescription
            Haptics.error()
        }
    }
}

/// Pick the purchase a statement line is, from what's recorded in the
/// statement's period. "Help me find this" asks the model, when there is one.
private struct FindPurchaseSheet: View {
    let line: ImportPage.Line
    let page: ImportPage
    let importId: String
    var onDone: () -> Void
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @Environment(\.ledgerAccent) private var accent
    @State private var search = ""
    @State private var suggested: String?
    @State private var asking = false
    @State private var note: String?
    @State private var errorText: String?

    private var candidates: [ImportPage.Candidate] {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        let list = page.candidates.filter {
            q.isEmpty || $0.itemName.lowercased().contains(q) || ($0.merchantName?.lowercased().contains(q) ?? false)
        }
        let lifted = list.filter { $0.id == suggested }
        return Array((lifted + list.filter { $0.id != suggested }).prefix(40))
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        Text(line.rawDescription).font(Typeface.body(15)).lineLimit(2)
                        Spacer()
                        Text(Format.money(abs(line.amountMinor), line.currency)).font(Typeface.body(15, .semibold)).monospacedDigit()
                    }
                    if page.assistAvailable {
                        Button { Task { await ask() } } label: {
                            HStack { if asking { ProgressView() }; Label("Help me find this", systemImage: "sparkles") }
                        }
                        .tint(accent)
                    }
                    if let note { Text(note).font(Typeface.body(13)).foregroundStyle(Palette.ink3) }
                }
                .listRowBackground(Palette.surface)
                Section("Recorded in this period") {
                    ForEach(candidates) { c in
                        Button { Task { await link(c) } } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(c.itemName).foregroundStyle(Palette.ink)
                                        if c.id == suggested { StateChip(text: "Best guess", color: accent, filled: true) }
                                    }
                                    Text([c.merchantName, Format.day(c.completedAt)].compactMap { $0 }.joined(separator: " · "))
                                        .font(Typeface.body(12)).foregroundStyle(Palette.ink3)
                                }
                                Spacer()
                                Text(Format.money(c.amountMinor, page.currency)).monospacedDigit().foregroundStyle(Palette.ink)
                            }
                        }
                    }
                }
                .listRowBackground(Palette.surface)
                if let errorText { Section { Text(errorText).foregroundStyle(Palette.deny) } }
            }
            .font(Typeface.body(16))
            .searchable(text: $search, prompt: "Search purchases")
            .scrollContentBackground(.hidden)
            .paperBackground()
            .navigationTitle("Find the purchase")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } } }
        }
    }

    private func ask() async {
        guard let api = session.api else { return }
        asking = true
        defer { asking = false }
        do {
            let r: SuggestResult = try await api.post("reconcile/\(importId)/suggest", body: ["lineId": line.id])
            suggested = r.purchaseId
            note = r.purchaseId == nil ? "Nothing recognizable in that line. Here's everything in the period."
                                       : "A guess is at the top. Check it against the statement line before you link it."
        } catch {
            session.handle(error)
            note = error.localizedDescription
        }
    }

    private func link(_ c: ImportPage.Candidate) async {
        guard let api = session.api else { return }
        do {
            try await api.page("reconcile/\(importId)", "link", fields: ["lineId": .one(line.id), "purchaseId": .one(c.id)])
            Haptics.success()
            onDone()
            dismiss()
        } catch {
            session.handle(error)
            errorText = error.localizedDescription
        }
    }
}

/// A line nothing matched, added to the ledger as a purchase (routed through
/// your approval rule like any other).
private struct AddFromLineSheet: View {
    let me: Me
    let line: ImportPage.Line
    let importId: String
    var onDone: () -> Void
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var itemName = ""
    @State private var categoryId: String?
    @State private var busy = false
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 4) {
                        Overline(text: "From your statement")
                        Text(line.rawDescription).font(Typeface.body(16)).foregroundStyle(Palette.ink)
                        Text(Format.money(abs(line.amountMinor), line.currency))
                            .font(Typeface.display(34)).monospacedDigit().foregroundStyle(Palette.ink)
                        Text(Format.day(line.postedAt)).font(Typeface.body(13)).foregroundStyle(Palette.ink3)
                    }
                    .padding(18)
                    .padding(.bottom, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(SlipShape().fill(Palette.surface).shadow(color: .black.opacity(0.12), radius: 10, y: 5))
                    LineField(placeholder: line.suggestedName ?? "What was it?", text: $itemName, large: true)
                    if !me.categories.isEmpty {
                        Overline(text: "Category")
                        FlowRow(spacing: 8, lineSpacing: 8) {
                            ForEach(me.categories) { c in
                                let on = categoryId == c.id
                                Button { categoryId = on ? nil : c.id } label: {
                                    Text([c.icon?.inColour, c.name].compactMap { $0 }.joined(separator: " "))
                                        .font(Typeface.body(15, on ? .semibold : .regular))
                                        .foregroundStyle(on ? Palette.paper : Palette.ink)
                                        .padding(.horizontal, 12)
                                        .frame(minHeight: 36)
                                        .background(Capsule().fill(on ? Palette.ink : Palette.surface))
                                        .overlay(Capsule().strokeBorder(on ? .clear : Palette.hairlineStrong))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    Text("It goes into the ledger dated as the bank posted it, and through your approval rule like anything else you log.")
                        .font(Typeface.body(13)).foregroundStyle(Palette.ink3)
                    if let errorText { Text(errorText).font(Typeface.body(14)).foregroundStyle(Palette.deny) }
                    SubmitButton(title: "Add to the ledger", busy: busy, enabled: true) { Task { await add() } }
                }
                .padding(20)
            }
            .paperBackground()
            .navigationTitle("Add it")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } } }
            .onAppear {
                if let s = line.suggestedCategory, let c = me.categories.first(where: { $0.name == s || $0.id == s }) { categoryId = c.id }
            }
        }
    }

    private func add() async {
        guard let api = session.api else { return }
        busy = true
        defer { busy = false }
        var f: [String: FormValue] = ["lineId": .one(line.id)]
        if !itemName.trimmingCharacters(in: .whitespaces).isEmpty { f["itemName"] = .one(itemName) }
        if let categoryId { f["categoryId"] = .one(categoryId) }
        do {
            try await api.page("reconcile/\(importId)", "create", fields: f)
            Haptics.success()
            onDone()
            dismiss()
        } catch {
            session.handle(error)
            errorText = error.localizedDescription
        }
    }
}

nonisolated struct SuggestResult: Decodable, Sendable {
    let purchaseId: String?
}

nonisolated struct ImportPage: Decodable, Sendable {
    struct Info: Decodable, Sendable {
        let id: String
        let synced: Bool
        let filename: String
        let lineCount: Int
        let periodStart: Date?
        let periodEnd: Date?
        let modelRead: Bool
        let closed: Bool
    }
    struct Purchase: Decodable, Sendable {
        let id: String
        let itemName: String
        let categoryIcon: String?
        let completedAt: Date?
    }
    struct Suggestion: Decodable, Sendable, Identifiable {
        let id: String
        let itemName: String
        let categoryIcon: String?
        let amountMinor: Int
        let state: String
    }
    struct Line: Decodable, Sendable, Identifiable {
        let id: String
        let postedAt: Date
        let amountMinor: Int
        let currency: String
        let rawDescription: String
        let matchState: String
        let matchReason: String?
        let suggestedName: String?
        let suggestedCategory: String?
        let suggestions: [Suggestion]
        let purchase: Purchase?
    }
    struct Candidate: Decodable, Sendable, Identifiable {
        let id: String
        let amountMinor: Int
        let completedAt: Date
        let itemName: String
        let merchantName: String?
    }
    let currency: String
    let assistAvailable: Bool
    let `import`: Info
    let lines: [Line]
    let candidates: [Candidate]
}
