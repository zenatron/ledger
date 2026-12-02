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
        .refreshable { await load() }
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
        VStack(alignment: .leading, spacing: 20) {
            Text("Import a CSV or PDF from your bank and check it against what's recorded here. Nothing is created, edited or deleted. Importing only marks what has cleared. A PDF is read on this phone; only the dates, amounts and descriptions are sent.")
                .font(Typeface.body(14))
                .foregroundStyle(Palette.ink2)

            Button { picking = true } label: {
                HStack(spacing: 14) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 18))
                        .foregroundStyle(accent)
                        .frame(width: 44, height: 44)
                        .background(Circle().fill(accent.opacity(0.16)))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Import a statement").font(Typeface.body(17, .semibold)).foregroundStyle(Palette.ink)
                        Text("A CSV or PDF from your bank").font(Typeface.body(14)).foregroundStyle(Palette.ink3)
                    }
                    Spacer()
                }
                .padding(16)
                .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Palette.surface))
                .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Palette.hairline))
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: "Cards", count: p.accounts.isEmpty ? nil : p.accounts.count) {
                    Button { addingCard = true } label: {
                        Label("Card", systemImage: "plus").font(Typeface.body(15, .medium)).foregroundStyle(accent)
                    }
                    .buttonStyle(.plain)
                    .padding(.trailing, p.accounts.isEmpty ? 0 : 8)
                }
                Text(p.accounts.isEmpty ? "Name your cards so a statement is matched only against purchases on that card."
                                        : p.accounts.map { [$0.name, $0.last4.map { "··\($0)" }].compactMap { $0 }.joined(separator: " ") }.joined(separator: " · "))
                    .font(Typeface.body(13))
                    .foregroundStyle(Palette.ink3)
                    .padding(.horizontal, 4)
            }

            if let errorText { Text(errorText).font(Typeface.body(14)).foregroundStyle(Palette.deny) }

            if p.imports.isEmpty {
                EmptyCard(symbol: "doc.text", title: "No statements yet",
                          text: "Most banks export a CSV from their transactions page, and a PDF statement works too. Import one and Ledger will match it against what's recorded here.")
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    SectionHeader(title: "Statements", count: p.imports.count)
                    CardStack {
                        ForEach(p.imports) { i in
                            Button { route = ImportRoute(id: i.id) } label: { importRow(i) }
                                .buttonStyle(RowPressStyle())
                                .contextMenu {
                                    Button(role: .destructive) { deleting = i } label: { Label("Delete…", systemImage: "trash") }
                                }
                        }
                    }
                }
            }
        }
    }

    private func importRow(_ i: ReconcilePage.Import) -> some View {
        let done = i.lineCount > 0 && i.confirmedCount >= i.lineCount
        return HStack(spacing: 14) {
            Image(systemName: done ? "checkmark.seal.fill" : "doc.text")
                .font(.system(size: 18))
                .foregroundStyle(done ? Palette.approve : accent)
                .frame(width: 44, height: 44)
                .background(Circle().fill((done ? Palette.approve : accent).opacity(0.14)))
            VStack(alignment: .leading, spacing: 3) {
                Text(i.filename).font(Typeface.body(16)).foregroundStyle(Palette.ink).lineLimit(1)
                Text(period(i)).font(Typeface.body(13)).foregroundStyle(Palette.ink3)
                Text("\(i.matchedCount) of \(i.lineCount) matched · \(i.confirmedCount) checked off")
                    .font(Typeface.body(13)).foregroundStyle(Palette.ink3)
            }
            Spacer()
            Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold)).foregroundStyle(Palette.ink4)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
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

    enum Stage { case reading, review, scanned, mapping, failed }

    private var filename: String { file.lastPathComponent }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    switch stage {
                    case .reading:
                        ProgressView("Reading \(filename)…").frame(maxWidth: .infinity).padding(.top, 60)
                    case .review: review
                    case .scanned: scanned
                    case .mapping: mapper
                    case .failed:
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
                CardStack {
                    ForEach(Array(rows.prefix(8).enumerated()), id: \.offset) { _, r in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(r.description).font(Typeface.body(15)).foregroundStyle(Palette.ink).lineLimit(1)
                                Text(r.date).font(Typeface.body(12)).foregroundStyle(Palette.ink3)
                            }
                            Spacer()
                            Text(r.amount).font(Typeface.body(15, .medium)).monospacedDigit().foregroundStyle(Palette.ink)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                    }
                }
                if rows.count > 8 {
                    Text("and \(rows.count - 8) more").font(Typeface.body(13)).foregroundStyle(Palette.ink3)
                }
            } else {
                Text("A CSV export, read by the server as on the web.").font(Typeface.body(14)).foregroundStyle(Palette.ink2)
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
            CardStack {
                columnPicker("Date", $dateCol)
                columnPicker("Amount", $amountCol)
                columnPicker("Description", $descriptionCol)
                HStack {
                    Text("Dates are").foregroundStyle(Palette.ink3)
                    Spacer()
                    Picker("Date order", selection: $dateOrder) {
                        Text("Month first").tag("MDY")
                        Text("Day first").tag("DMY")
                        Text("Year first").tag("YMD")
                    }
                    .tint(Palette.ink)
                }
                .font(Typeface.body(17))
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                SwitchRow(title: "Spending shows as positive", hint: "Flip the sign if your bank lists money out as positive numbers.", isOn: $invert)
            }
            cardPicker
            SubmitButton(title: "Import and match", busy: busy, enabled: true) { Task { await upload(explicit: true) } }
        }
    }

    private func columnPicker(_ label: String, _ value: Binding<Int>) -> some View {
        HStack {
            Text(label).foregroundStyle(Palette.ink3)
            Spacer()
            Picker(label, selection: value) {
                ForEach(Array(headers.enumerated()), id: \.offset) { i, h in Text(h.isEmpty ? "Column \(i + 1)" : h).tag(i) }
            }
            .tint(Palette.ink)
        }
        .font(Typeface.body(17))
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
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
                dateCol = 0
                amountCol = min(1, max(0, headers.count - 1))
                descriptionCol = min(2, max(0, headers.count - 1))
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
