import SwiftUI
import UniformTypeIdentifiers

/// Reconcile: check a bank statement against what's recorded here. Nothing
/// is created, edited or deleted by importing; it only marks what cleared. A
/// PDF is read on this phone, and only its dates, amounts and descriptions go
/// to the server.
struct ReconcileScreen: View {
    let me: Me
    @Environment(Session.self) private var session
    @Environment(\.ledgerAccent) private var accent
    @State private var page: ReconcilePage?
    @State private var loadError: Error?
    @State private var picking = false
    @State private var importing: URL?
    @State private var addingCard = false
    @State private var deleting: ReconcilePage.Import?
    @State private var errorText: String?

    var body: some View {
        ScrollView {
            LoadGate(value: page, error: loadError) { p in content(p) }
                .padding(20)
        }
        .paperBackground()
        .navigationTitle("Reconcile")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await load()
            #if DEBUG
            // `-LedgerImportFile <path>`: a UI test hands a statement straight to the
            // import sheet (the Files picker is the system's, not ours to drive).
            if let path = UserDefaults.standard.string(forKey: "LedgerImportFile"), importing == nil {
                importing = URL(fileURLWithPath: path)
            }
            #endif
        }
        .pullToRefresh { _ in await load() }
        .onChange(of: Connectivity.shared.reconnects) { Task { await load() } }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.pdf, .commaSeparatedText, .plainText]) { result in
            if case .success(let url) = result { importing = url }
        }
        .sheet(item: Binding(get: { importing.map { URLBox(url: $0) } }, set: { importing = $0?.url })) { box in
            if let p = page {
                ImportStatementSheet(me: me, file: box.url, page: p) { id in
                    Task {
                        await load()
                        if let id { route = ImportRoute(id: id) }
                    }
                }
            }
        }
        .sheet(isPresented: $addingCard) { AddCardSheet { Task { await load() } } }
        .navigationDestination(item: $route) { r in ImportScreen(me: me, importId: r.id) }
        .confirmationDialog("Delete \(deleting?.filename ?? "this statement")?",
                            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible, presenting: deleting) { i in
            Button("Delete", role: .destructive) { Task { await delete(i) } }
        } message: { _ in
            Text("The statement and its matches go. Purchases aren't touched.")
        }
    }

    @State private var route: ImportRoute?

    @ViewBuilder
    private func content(_ p: ReconcilePage) -> some View {
        VStack(alignment: .leading, spacing: 26) {
            feed(first: p.imports.isEmpty)

            if let errorText { Text(errorText).font(Typeface.body(14)).foregroundStyle(Palette.deny) }

            if !p.imports.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    SectionHeader(title: "Statements", count: p.imports.count)
                    VStack(spacing: 0) {
                        ForEach(Array(p.imports.enumerated()), id: \.element.id) { n, i in
                            if n > 0 { Rule().padding(.horizontal, 16) }
                            Button { route = ImportRoute(id: i.id) } label: { importRow(i) }
                                .buttonStyle(RowPressStyle())
                                .contextMenu {
                                    Button(role: .destructive) { deleting = i } label: { Label("Delete…", systemImage: "trash") }
                                }
                        }
                    }
                    .paperSheet()
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                SectionHeader(title: "Cards", count: p.accounts.isEmpty ? nil : p.accounts.count) {
                    Button { addingCard = true } label: {
                        Label("Card", systemImage: "plus").font(Typeface.body(15, .medium)).foregroundStyle(accent)
                            .frame(minHeight: 44)
                    }
                    .buttonStyle(.plain)
                    .padding(.trailing, p.accounts.isEmpty ? 0 : 8)
                }
                if p.accounts.isEmpty {
                    Text("Name your cards so a statement is matched only against purchases on that card.")
                        .font(Typeface.body(13)).foregroundStyle(Palette.ink3).padding(.horizontal, 4)
                } else {
                    FlowRow(spacing: 8, lineSpacing: 8) {
                        ForEach(p.accounts) { a in
                            Text([a.name, a.last4.map { "··\($0)" }].compactMap { $0 }.joined(separator: " "))
                                .font(Typeface.body(14, .medium))
                                .foregroundStyle(Palette.ink)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.hairlineStrong))
                        }
                    }
                }
            }

            Text("Nothing is created, edited or deleted by importing. It only marks what has cleared. A PDF is read on this phone; only the dates, amounts and descriptions are sent.")
                .font(Typeface.body(13))
                .foregroundStyle(Palette.ink3)
                .padding(.horizontal, 4)
        }
    }

    /// The statements in their clip: tap to feed one in.
    private func feed(first: Bool) -> some View {
        Button { picking = true } label: {
            VStack(spacing: 10) {
                Image("statements")
                    .resizable()
                    .scaledToFit()
                    .frame(height: first ? 240 : 170)
                    .accessibilityHidden(true)
                Text("Import a statement")
                    .font(Typeface.body(17, .semibold, relativeTo: .headline))
                    .foregroundStyle(Palette.paper)
                    .padding(.horizontal, 24)
                    .frame(minHeight: 50)
                    .background(Capsule().fill(Palette.ink))
                Text(first ? "Most banks export a CSV from their transactions page, and a PDF statement works too. Ledger matches it against what's recorded here."
                           : "A CSV or PDF from your bank")
                    .font(Typeface.body(14))
                    .foregroundStyle(Palette.ink3)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
    }

    private func importRow(_ i: ReconcilePage.Import) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(i.filename).font(Typeface.body(16, .medium)).foregroundStyle(Palette.ink).lineLimit(2)
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold)).foregroundStyle(Palette.ink4)
                    .accessibilityHidden(true)
            }
            Text(period(i)).font(Typeface.body(13)).foregroundStyle(Palette.ink3)
            tally(i)
            Text("\(i.matchedCount) of \(i.lineCount) matched · \(i.confirmedCount) checked off")
                .font(Typeface.body(13)).foregroundStyle(Palette.ink3)
        }
        .padding(16)
        .contentShape(Rectangle())
    }

    /// A box a line, ticked for each one checked off.
    @ViewBuilder
    private func tally(_ i: ReconcilePage.Import) -> some View {
        if i.lineCount > 30 {
            Ribbon(parts: [.init(id: "done", color: Palette.ink2, minor: i.confirmedCount),
                           .init(id: "left", color: Palette.surfaceHi, minor: max(0, i.lineCount - i.confirmedCount))], height: 8)
        } else if i.lineCount > 0 {
            FlowRow(spacing: 5, lineSpacing: 5) {
                ForEach(0..<i.lineCount, id: \.self) { n in
                    MarkBox(mark: n < i.confirmedCount ? .ticked : .waiting).scaleEffect(0.6).frame(width: 14, height: 14)
                }
            }
            .padding(.vertical, 3)
            .dynamicTypeSize(.large)
            .accessibilityHidden(true)
        }
    }

    private func period(_ i: ReconcilePage.Import) -> String {
        if let a = i.periodStart, let b = i.periodEnd { return "\(Format.day(a)) – \(Format.day(b))" }
        return "Imported \(Format.day(i.createdAt))"
    }

    private func load() async {
        guard let api = session.api else { return }
        do {
            page = try await api.get("reconcile")
            loadError = nil
        } catch {
            session.handle(error)
            loadError = error
        }
    }

    private func delete(_ i: ReconcilePage.Import) async {
        guard let api = session.api else { return }
        do {
            try await api.page("reconcile", "delete", fields: ["importId": .one(i.id)])
            Haptics.warning()
            await load()
        } catch {
            session.handle(error)
            errorText = error.localizedDescription
        }
    }
}

struct ImportRoute: Hashable, Identifiable {
    let id: String
}

struct URLBox: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}

/// From a file to a statement on the server: read it (on the phone, for a
/// PDF), show what was found, and post the rows. A CSV whose columns can't be
/// told apart gets the column mapper; a scanned PDF can be read by the model,
/// with the person's say-so, and is marked as read from a picture.
struct ImportStatementSheet: View {
    let me: Me
    let file: URL
    let page: ReconcilePage
    var onDone: (String?) -> Void

    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @Environment(\.ledgerAccent) private var accent

    @State private var stage = Stage.reading
    @State private var csv = ""
    @State private var format = "csv"
    @State private var rows: [StatementReader.Row] = []
    @State private var confidence = "high"
    @State private var pageCount = 0
    @State private var modelRead = false
    @State private var accountId = ""
    @State private var headers: [String] = []
    @State private var dateCol = 0
    @State private var amountCol = 1
    @State private var descriptionCol = 2
    @State private var invert = false
    @State private var dateOrder = "MDY"
    @State private var busy = false
    @State private var errorText: String?
    @Environment(\.dynamicTypeSize) private var typeSize

    enum Stage { case reading, review, scanned, mapping, failed }

    private var filename: String { file.lastPathComponent }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    switch stage {
                    case .reading:
                        art(160)
                        ProgressView("Reading \(filename)…").frame(maxWidth: .infinity)
                    case .review: review
                    case .scanned: scanned
                    case .mapping: mapper
                    case .failed:
                        art(150).saturation(0.2).opacity(0.7)
                        Text("Nothing was imported").font(Typeface.display(22)).foregroundStyle(Palette.ink)
                        Text(errorText ?? "That file couldn't be read.").font(Typeface.body(15)).foregroundStyle(Palette.deny)
                    }
                    if stage != .failed, let errorText {
                        Text(errorText).font(Typeface.body(14)).foregroundStyle(Palette.deny)
                    }
                }
                .padding(20)
            }
            .paperBackground()
            .navigationTitle(filename)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } } }
            .task { await read() }
        }
        .interactiveDismissDisabled(busy)
    }

    private var cardPicker: some View {
        Group {
            if !page.accounts.isEmpty {
                HStack {
                    Text("Card").foregroundStyle(Palette.ink3)
                    Spacer()
                    Picker("Card", selection: $accountId) {
                        Text("Any purchase").tag("")
                        ForEach(page.accounts) { a in
                            Text([a.name, a.last4.map { "··\($0)" }].compactMap { $0 }.joined(separator: " ")).tag(a.id)
                        }
                    }
                    .tint(Palette.ink)
                }
                .font(Typeface.body(17))
            }
        }
    }

    private var review: some View {
        VStack(alignment: .leading, spacing: 14) {
            if format == "pdf" {
                Text(modelRead
                     ? "Read from a picture of the statement. Check each amount against it before you rely on the match."
                     : "Read on this phone. \(rows.count) \(rows.count == 1 ? "transaction" : "transactions") found across \(pageCount) \(pageCount == 1 ? "page" : "pages")\(confidence == "low" ? ", though it didn't look much like a statement: check them" : "").")
                    .font(Typeface.body(14))
                    .foregroundStyle(modelRead || confidence == "low" ? Palette.pending : Palette.ink2)
                printed(rows.prefix(8).map { ($0.date, $0.description, $0.amount) })
                if rows.count > 8 {
                    Text("and \(rows.count - 8) more").font(Typeface.body(13)).foregroundStyle(Palette.ink3)
                }
            } else {
                Text("A CSV export, read by the server as on the web.").font(Typeface.body(14)).foregroundStyle(Palette.ink2)
                art(150)
            }
            cardPicker
            SubmitButton(title: "Import and match", busy: busy, enabled: format == "csv" || !rows.isEmpty) {
                Task { await upload(explicit: false) }
            }
        }
    }

    private var scanned: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("This PDF is a picture of a statement, with no text to read.")
                .font(Typeface.body(16, .semibold))
                .foregroundStyle(Palette.ink)
            if let reason = page.vision.reason, !page.vision.allowed {
                Text(reason).font(Typeface.body(14)).foregroundStyle(Palette.ink2)
            } else {
                Text("Your workspace's model can read the pages. They're sent to it as images, \(min(pageCount, 10)) of them, and you check what it finds before anything is imported.")
                    .font(Typeface.body(14))
                    .foregroundStyle(Palette.ink2)
                SubmitButton(title: "Have the model read it", busy: busy, enabled: true) { Task { await readScanned() } }
            }
        }
    }

    private var mapper: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Couldn't work out which columns are which. Point them out.")
                .font(Typeface.body(15))
                .foregroundStyle(Palette.ink2)
            VStack(spacing: 0) {
                columnPicker("Date", $dateCol)
                Rule().padding(.horizontal, 16)
                columnPicker("Amount", $amountCol)
                Rule().padding(.horizontal, 16)
                columnPicker("Description", $descriptionCol)
                Rule().padding(.horizontal, 16)
                choice("Dates are") {
                    Picker("Date order", selection: $dateOrder) {
                        Text("Month first").tag("MDY")
                        Text("Day first").tag("DMY")
                        Text("Year first").tag("YMD")
                    }
                    .tint(Palette.ink)
                }
                Rule().padding(.horizontal, 16)
                SwitchRow(title: "Spending shows as positive", hint: "Flip the sign if your bank lists money out as positive numbers.", isOn: $invert)
            }
            .paperSheet()
            if !sampleRows.isEmpty {
                Overline(text: "Your first rows, read this way")
                printed(sampleRows.map { r in
                    (cell(r, dateCol), cell(r, descriptionCol), cell(r, amountCol))
                })
            }
            cardPicker
            SubmitButton(title: "Import and match", busy: busy, enabled: true) { Task { await upload(explicit: true) } }
        }
    }

    /// The first rows under the header, to show what each choice picks out.
    private var sampleRows: [[String]] {
        csv.split(whereSeparator: \.isNewline).dropFirst().prefix(3).map { Self.cells(String($0)) }
    }

    /// A first guess from what's in the first rows, to be corrected: a date
    /// has two separators in it, an amount is a number, the description is words.
    private func guessColumns() {
        let rows = sampleRows
        func first(_ test: (String) -> Bool) -> Int? {
            headers.indices.first { i in !rows.isEmpty && rows.allSatisfy { test(cell($0, i).trimmingCharacters(in: .whitespaces)) } }
        }
        func isDate(_ s: String) -> Bool { s.filter { "-/.".contains($0) }.count == 2 && s.allSatisfy { $0.isNumber || "-/.".contains($0) } }
        func isAmount(_ s: String) -> Bool { !s.isEmpty && !isDate(s) && s.contains(where: \.isNumber) && s.allSatisfy { $0.isNumber || "-+.,() $€£".contains($0) } }
        dateCol = first(isDate) ?? 0
        amountCol = first(isAmount) ?? min(1, max(0, headers.count - 1))
        descriptionCol = first { $0.contains(where: \.isLetter) } ?? min(2, max(0, headers.count - 1))
        let parts = rows.map { cell($0, dateCol).split { "-/.".contains($0) }.compactMap { Int($0) } }
        if parts.contains(where: { ($0.first ?? 0) > 31 }) { dateOrder = "YMD" }
        else if parts.contains(where: { ($0.first ?? 0) > 12 }) { dateOrder = "DMY" }
    }

    private func cell(_ row: [String], _ i: Int) -> String { i < row.count ? row[i] : "" }

    /// One CSV line, quotes honoured: enough for a preview.
    private static func cells(_ line: String) -> [String] {
        var out = [""], quoted = false
        for c in line {
            if c == "\"" { quoted.toggle() }
            else if c == ",", !quoted { out.append("") }
            else { out[out.count - 1].append(c) }
        }
        return out
    }

    /// Transactions as they'd print: date and description, the amount at the right.
    private func printed(_ rows: [(String, String, String)]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { i, r in
                if i > 0 { Rule().padding(.horizontal, 16) }
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(r.1).font(Typeface.body(15)).foregroundStyle(Palette.ink).lineLimit(1)
                        Text(r.0).font(Typeface.body(12)).foregroundStyle(Palette.ink3)
                    }
                    Spacer()
                    Text(r.2).font(Typeface.body(15, .medium)).monospacedDigit().foregroundStyle(Palette.ink)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }
        }
        .paperSheet()
    }

    private func art(_ height: CGFloat) -> some View {
        Image("statements").resizable().scaledToFit().frame(height: height)
            .frame(maxWidth: .infinity)
            .accessibilityHidden(true)
    }

    /// A label and its menu, stacked when the type is too large to share a line.
    private func choice(_ label: String, @ViewBuilder _ menu: () -> some View) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout())
        return layout {
            Text(label).foregroundStyle(Palette.ink3)
            if !typeSize.isAccessibilitySize { Spacer() }
            menu()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .font(Typeface.body(17))
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private func columnPicker(_ label: String, _ value: Binding<Int>) -> some View {
        choice(label) {
            Picker(label, selection: value) {
                ForEach(Array(headers.enumerated()), id: \.offset) { i, h in Text(h.isEmpty ? "Column \(i + 1)" : h).tag(i) }
            }
            .tint(Palette.ink)
        }
    }

    private func read() async {
        let access = file.startAccessingSecurityScopedResource()
        defer { if access { file.stopAccessingSecurityScopedResource() } }
        if file.pathExtension.lowercased() == "pdf" {
            format = "pdf"
            do {
                let r = try StatementReader.read(file)
                pageCount = r.pageCount
                if r.isScanned {
                    // Kept for rendering if the person asks for the model.
                    scannedPages = StatementReader.renderPages(file, limit: 10)
                    stage = .scanned
                } else {
                    rows = r.reading.rows
                    csv = r.reading.csv
                    confidence = r.reading.confidence
                    stage = rows.isEmpty ? .failed : .review
                    if rows.isEmpty { errorText = "No transactions found in that PDF. Most banks also offer a CSV export, which reads more reliably." }
                }
            } catch {
                errorText = error.localizedDescription
                stage = .failed
            }
        } else {
            do {
                let data = try Data(contentsOf: file)
                guard data.count <= 5_000_000 else {
                    errorText = "That file is too large to import."
                    stage = .failed
                    return
                }
                csv = String(decoding: data, as: UTF8.self)
                format = "csv"
                stage = .review
            } catch {
                errorText = error.localizedDescription
                stage = .failed
            }
        }
    }

    @State private var scannedPages: [Data] = []

    private func readScanned() async {
        guard let api = session.api else { return }
        busy = true
        defer { busy = false }
        do {
            let files = scannedPages.enumerated().map { (field: "pages", name: "page-\($0.offset + 1).jpg", type: "image/jpeg", data: $0.element) }
            let r: ScannedRead = try await api.multipart("reconcile/read-pages", files: files)
            guard !r.rows.isEmpty else {
                errorText = "The model couldn't make out any transactions on those pages."
                return
            }
            rows = r.rows
            csv = try StatementReader.csv(r.rows)
            modelRead = true
            stage = .review
        } catch {
            session.handle(error)
            errorText = error.localizedDescription
        }
    }

    private func upload(explicit: Bool) async {
        guard let api = session.api else { return }
        busy = true
        defer { busy = false }
        var f: [String: FormValue] = ["csv": .one(csv), "format": .one(format), "filename": .one(filename),
                                      "accountId": .one(accountId)]
        if modelRead { f["modelRead"] = "true" }
        if explicit {
            f["dateCol"] = .one(String(dateCol))
            f["amountCol"] = .one(String(amountCol))
            f["descriptionCol"] = .one(String(descriptionCol))
            f["dateOrder"] = .one(dateOrder)
            if invert { f["invertAmount"] = "on" }
        }
        do {
            let r = try await api.page("reconcile", "upload", fields: f, as: RedirectResult.self)
            Haptics.success()
            let id = r?.redirect?.split(separator: "/").last.map(String.init)
            dismiss()
            onDone(id)
        } catch {
            session.handle(error)
            if let m = error.formData(MappingNeeded.self), m.needsMapping == true {
                headers = m.headers ?? []
                if let c = m.csv { csv = c }
                guessColumns()
                errorText = nil
                stage = .mapping
            } else {
                errorText = error.localizedDescription
            }
        }
    }
}

private struct AddCardSheet: View {
    var onDone: () -> Void
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var last4 = ""
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                LineField(placeholder: "Name: Joint Visa, Alice's Amex…", text: $name, large: true)
                LineField(placeholder: "Last 4 digits (optional)", text: $last4)
                    .keyboardType(.numberPad)
                    .onChange(of: last4) { _, v in last4 = String(v.filter(\.isNumber).prefix(4)) }
                if let errorText { Text(errorText).font(Typeface.body(14)).foregroundStyle(Palette.deny) }
                Spacer()
            }
            .padding(20)
            .paperBackground()
            .navigationTitle("New card")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") { Task { await add() } }
                        .buttonStyle(.glassProminent)
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .presentationDetents([.medium])
    }

    private func add() async {
        guard let api = session.api else { return }
        do {
            try await api.page("reconcile", "addAccount", fields: ["name": .one(name), "last4": .one(last4)])
            Haptics.success()
            onDone()
            dismiss()
        } catch {
            session.handle(error)
            errorText = error.localizedDescription
        }
    }
}

nonisolated struct RedirectResult: Decodable, Sendable {
    let redirect: String?
}

nonisolated struct MappingNeeded: Decodable, Sendable {
    let needsMapping: Bool?
    let headers: [String]?
    let csv: String?
}

nonisolated struct ScannedRead: Decodable, Sendable {
    let rows: [StatementReader.Row]
}

nonisolated struct ReconcilePage: Decodable, Sendable {
    struct Import: Decodable, Sendable, Identifiable {
        let id: String
        let filename: String
        let createdAt: Date
        let lineCount: Int
        let matchedCount: Int
        let confirmedCount: Int
        let periodStart: Date?
        let periodEnd: Date?

        private enum Keys: String, CodingKey {
            case id, filename, createdAt, lineCount, matchedCount, confirmedCount, periodStart, periodEnd
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            id = try c.decode(String.self, forKey: .id)
            filename = try c.decode(String.self, forKey: .filename)
            createdAt = try c.decode(Date.self, forKey: .createdAt)
            lineCount = try c.flexInt(.lineCount)
            matchedCount = try c.flexInt(.matchedCount)
            // A raw SQL count, which Postgres hands back as text.
            confirmedCount = try c.flexInt(.confirmedCount)
            periodStart = try c.decodeIfPresent(Date.self, forKey: .periodStart)
            periodEnd = try c.decodeIfPresent(Date.self, forKey: .periodEnd)
        }
    }
    struct Account: Decodable, Sendable, Identifiable {
        let id: String
        let name: String
        let last4: String?
    }
    struct Vision: Decodable, Sendable {
        let allowed: Bool
        let reason: String?
    }
    let currency: String
    let imports: [Import]
    let accounts: [Account]
    let vision: Vision
}

nonisolated extension KeyedDecodingContainer {
    /// A number the server may send as a number or as its digits.
    func flexInt(_ key: Key) throws -> Int {
        if let n = try? decode(Int.self, forKey: key) { return n }
        if let s = try? decode(String.self, forKey: key), let n = Int(s) { return n }
        return 0
    }
}
