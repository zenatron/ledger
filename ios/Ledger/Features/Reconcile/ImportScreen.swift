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
        .refreshable { await load() }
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
        .sheet(item: $adding) { line in
            AddFromLineSheet(me: me, line: line, importId: importId) { Task { await load() } }
        }
    }

    @ViewBuilder
    private func content(_ p: ImportPage) -> some View {
        let proposed = p.lines.filter { $0.matchState == "matched" }
        let open = p.lines.filter { $0.matchState == "unmatched" }
        let done = p.lines.filter { ["confirmed", "ignored", "private"].contains($0.matchState) }
        VStack(alignment: .leading, spacing: 22) {
            summary(p, done: done.count)
            if p.import.modelRead {
                Text("This statement was read from a picture. Check each amount against the statement before you rely on a match.")
                    .font(Typeface.body(14))
                    .foregroundStyle(Palette.pending)
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Palette.pending.opacity(0.12)))
            }
            if let errorText { Text(errorText).font(Typeface.body(14)).foregroundStyle(Palette.deny) }

            if !proposed.isEmpty {
                section("Looks like a match", proposed.count, Palette.approve) {
                    ForEach(proposed) { l in lineRow(l, p) }
                }
            }
            if !open.isEmpty {
                section("Nothing matched", open.count, Palette.pending) {
                    ForEach(open) { l in lineRow(l, p) }
                }
            }
            if !done.isEmpty {
                section("Accounted for", done.count, Palette.ink3) {
                    ForEach(done) { l in lineRow(l, p) }
                }
            }
        }
    }

    private func summary(_ p: ImportPage, done: Int) -> some View {
        let total = p.lines.count
        return VStack(alignment: .leading, spacing: 10) {
            Overline(text: p.import.closed ? "Reconciled" : "Statement")
            Text("\(done) of \(total) accounted for")
                .font(Typeface.display(26))
                .foregroundStyle(Palette.ink)
            if total > 0 {
                Ribbon(parts: [.init(id: "done", color: Palette.approve, minor: done),
                               .init(id: "left", color: Palette.surfaceHi, minor: max(0, total - done))])
            }
            if let a = p.import.periodStart, let b = p.import.periodEnd {
                Text("\(Format.day(a)) – \(Format.day(b))\(p.import.synced ? " · synced from your bank" : "")")
                    .font(Typeface.body(13)).foregroundStyle(Palette.ink3)
            }
            if !p.import.synced {
                Button(p.import.closed ? "Reopen" : "Mark reconciled") {
                    Task { await act(p.import.closed ? "reopen" : "close", [:]) }
                }
                .font(Typeface.body(15, .semibold))
                .foregroundStyle(accent)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Palette.hairline))
    }

    private func section<C: View>(_ title: String, _ count: Int, _ color: Color, @ViewBuilder _ rows: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Overline(text: title, color: color)
                Spacer()
                Text("\(count)").font(Typeface.body(13, .semibold)).foregroundStyle(Palette.ink3)
            }
            .padding(.horizontal, 4)
            CardStack { rows() }
        }
    }

    private func lineRow(_ l: ImportPage.Line, _ p: ImportPage) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(l.rawDescription).font(Typeface.body(15)).foregroundStyle(Palette.ink).lineLimit(2)
                    Text(Format.day(l.postedAt)).font(Typeface.body(12)).foregroundStyle(Palette.ink3)
                }
                Spacer()
                // Negative is money out, as the bank had it; shown without the sign.
                Text((l.amountMinor > 0 ? "+" : "") + Format.money(abs(l.amountMinor), l.currency))
                    .font(Typeface.body(15, .semibold)).monospacedDigit()
                    .foregroundStyle(l.amountMinor > 0 ? Palette.approve : Palette.ink)
            }
            switch l.matchState {
            case "matched":
                if let pu = l.purchase { purchaseLine(pu, p.currency) }
                if let reason = l.matchReason, reason != "amount, date and description" {
                    Text("Matched on \(reason)").font(Typeface.body(12)).foregroundStyle(Palette.pending)
                }
                HStack(spacing: 10) {
                    actionButton("Check it off", filled: true) { Task { await act("confirm", ["lineId": .one(l.id)]) } }
                    actionButton("Not this one") { Task { await act("unlink", ["lineId": .one(l.id)]) } }
                }
            case "unmatched":
                if let first = l.suggestions.first {
                    Text("Did you mean").font(Typeface.body(13)).foregroundStyle(Palette.ink3)
                    ForEach(l.suggestions.prefix(3)) { s in
                        Button {
                            Task {
                                let action = s.state == "completed" ? "link" : "settle"
                                await act(action, ["lineId": .one(l.id), "purchaseId": .one(s.id)])
                            }
                        } label: {
                            HStack {
                                Text([s.categoryIcon, s.itemName].compactMap { $0 }.joined(separator: " "))
                                    .font(Typeface.body(14)).foregroundStyle(Palette.ink)
                                if s.state != "completed" { StateChip(text: "Not bought yet", color: Palette.pending, filled: true) }
                                Spacer()
                                Text(Format.money(s.amountMinor, p.currency)).font(Typeface.body(14)).monospacedDigit()
                                Image(systemName: "link").foregroundStyle(accent)
                            }
                            .padding(10)
                            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.surface2))
                        }
                        .buttonStyle(.plain)
                        .id(first.id + s.id)
                    }
                }
                HStack(spacing: 10) {
                    actionButton("Find it") { finding = l }
                    if l.amountMinor < 0 {
                        if p.import.modelRead {
                            // A transcribed figure is retyped by a person, never promoted by a tap.
                            actionButton("Log this") {
                                AppRoutes.shared.describe = "\(Format.money(-l.amountMinor, l.currency)) at \(l.rawDescription) on \(Format.day(l.postedAt))"
                                AppRoutes.shared.tab = 0
                            }
                        } else {
                            actionButton("Add it") { adding = l }
                        }
                    }
                    actionButton("Not a purchase") { Task { await act("ignore", ["lineId": .one(l.id)]) } }
                }
            case "confirmed":
                if let pu = l.purchase { purchaseLine(pu, p.currency) }
                HStack {
                    Label("Checked off", systemImage: "checkmark.circle.fill").font(Typeface.body(13)).foregroundStyle(Palette.approve)
                    Spacer()
                    Button("Undo") { Task { await act("unlink", ["lineId": .one(l.id)]) } }
                        .font(Typeface.body(13, .semibold)).foregroundStyle(Palette.ink3)
                }
            case "ignored":
                HStack {
                    Text("Set aside: not a purchase").font(Typeface.body(13)).foregroundStyle(Palette.ink3)
                    Spacer()
                    Button("Back in review") { Task { await act("unignore", ["lineId": .one(l.id)]) } }
                        .font(Typeface.body(13, .semibold)).foregroundStyle(accent)
                }
            default:
                Text("Accounted for, hidden from you").font(Typeface.body(13)).foregroundStyle(Palette.seal)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private func purchaseLine(_ pu: ImportPage.Purchase, _ currency: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.turn.down.right").foregroundStyle(Palette.ink4)
            Text([pu.categoryIcon, pu.itemName].compactMap { $0 }.joined(separator: " "))
                .font(Typeface.body(14)).foregroundStyle(Palette.ink2)
            Spacer()
            if let at = pu.completedAt { Text(Format.day(at)).font(Typeface.body(12)).foregroundStyle(Palette.ink3) }
        }
    }

    private func actionButton(_ title: String, filled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(Typeface.body(14, .semibold))
                .foregroundStyle(filled ? Palette.paper : Palette.ink)
                .padding(.horizontal, 12)
                .frame(minHeight: 34)
                .background(Capsule().fill(filled ? Palette.ink : Palette.surface2))
        }
        .buttonStyle(.plain)
    }

    private func load() async {
        guard let api = session.api else { return }
        do {
            page = try await api.get("reconcile/\(importId)")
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

    private func act(_ action: String, _ fields: [String: FormValue]) async {
        guard let api = session.api else { return }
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
                    HStack {
                        Text(line.rawDescription).font(Typeface.body(15)).foregroundStyle(Palette.ink2)
                        Spacer()
                        Text(Format.money(abs(line.amountMinor), line.currency)).font(Typeface.display(24)).monospacedDigit()
                    }
                    LineField(placeholder: line.suggestedName ?? "What was it?", text: $itemName, large: true)
                    if !me.categories.isEmpty {
                        Overline(text: "Category")
                        FlowRow(spacing: 8, lineSpacing: 8) {
                            ForEach(me.categories) { c in
                                let on = categoryId == c.id
                                Button { categoryId = on ? nil : c.id } label: {
                                    Text([c.icon, c.name].compactMap { $0 }.joined(separator: " "))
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
