import CoreLocation
import PhotosUI
import SwiftUI

/// Log what you bought, or ask before buying: one slip of till paper, two
/// intents. The server's approval policy decides where each one lands, exactly
/// as on the web. What you usually buy waits above the keyboard.
struct NewPurchaseSheet: View {
    let me: Me
    /// A sentence to read into the fields on open (Harmony's "log a purchase").
    var describe: String? = nil
    var onCreated: (Created) -> Void = { _ in }

    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @Environment(\.ledgerAccent) private var accent

    @State private var intent: NewPurchase.Intent = .log
    @State private var amount = ""
    @State private var itemName = ""
    @State private var categoryId: String?
    @State private var merchant = ""
    @State private var note = ""
    @State private var spentOn = Date.now
    @State private var photo: UIImage?
    @State private var pickedItem: PhotosPickerItem?
    @State private var showCamera = false
    @State private var pinHere = false
    @State private var location = OneShotLocation()
    @State private var busy = false
    @State private var errorText: String?
    @State private var created = 0
    @State private var describeText = ""
    @State private var parsing = false
    @State private var describeNote: String?
    /// The sentence line shows once it's wanted.
    @State private var saying = false
    @State private var usuals: [Usual] = []
    @State private var month: Activity?
    /// The slip has been handed in, and is on its way out.
    @State private var sent = false
    @FocusState private var focus: Field?
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.dynamicTypeSize) private var typeSize
    private var valueSide: TextAlignment { typeSize.isAccessibilitySize ? .leading : .trailing }

    private enum Field { case amount, item, merchant, note, describe }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Picker("Kind", selection: $intent) {
                        Text("Log a purchase").tag(NewPurchase.Intent.log)
                        Text("Ask first").tag(NewPurchase.Intent.request)
                    }
                    .pickerStyle(.segmented)
                    .padding(.top, 4)

                    if saying { describeLine.padding(.top, 14) }

                    slip.padding(.top, 16)

                    extras.padding(.top, 20)

                    if let errorText {
                        Text(errorText)
                            .font(Typeface.body(15))
                            .foregroundStyle(Palette.deny)
                            .padding(.top, 16)
                    }

                }
                .padding(.horizontal, 20)
                .padding(.bottom, 32)
            }
            .scrollDismissesKeyboard(.immediately)
            .safeAreaBar(edge: .bottom, spacing: 0) { bottomBar }
            .scrollEdgeEffectStyle(.soft, for: .vertical)
            .animation(.snappy(duration: 0.25), value: saying)
            .animation(.snappy(duration: 0.25), value: intent)
            .task { await loadHelp() }
            .paperBackground()
            .navigationTitle(intent == .log ? "New purchase" : "Ask first")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) { dismiss() }
                }
                // Always reachable, keyboard up or not — the bottom button can hide.
                ToolbarItem(placement: .confirmationAction) {
                    Button(intent == .log ? "Log" : "Ask") { Task { await submit() } }
                        .buttonStyle(.glassProminent)
                        .disabled(busy || !canSubmit)
                }
            }
            // Focus the amount once the sheet has settled; doing it in the same
            // frame as presentation leaves the keyboard half-attached.
            .task {
                if let describe, !describe.isEmpty {
                    saying = true
                    describeText = describe
                    await parseDescription()
                    return
                }
                try? await Task.sleep(for: .milliseconds(350))
                if focus == nil && amount.isEmpty { focus = .amount }
            }
            .onChange(of: pickedItem) { _, item in Task { await loadPicked(item) } }
            .fullScreenCover(isPresented: $showCamera) {
                CameraPicker(image: $photo).ignoresSafeArea()
            }
            .sensoryFeedback(.success, trigger: created)
            .sensoryFeedback(.selection, trigger: intent)
            .sensoryFeedback(.error, trigger: errorText) { _, new in new != nil }
        }
        .interactiveDismissDisabled(busy)
    }

    // MARK: pieces

    private var slip: some View {
        VStack(spacing: 0) {
            ServiceMark(label: ServiceMark.known(Self.filled(merchant), Self.filled(itemName)), emoji: category?.icon, symbol: "bag",
                        tint: category?.color.map { Palette.tint($0) }, size: 56)
                .padding(.top, 20)
            amountField.padding(.top, 6)
            TextField("What was it?", text: $itemName)
                .font(Typeface.body(20, .medium))
                .foregroundStyle(Palette.ink)
                .multilineTextAlignment(.center)
                .focused($focus, equals: .item)
                .submitLabel(.next)
                .onSubmit { focus = .merchant }
                .frame(minHeight: 44)
            if let effect {
                Text(effect.text(me.workspace.currency))
                    .font(Typeface.body(15, effect.leftMinor < 0 ? .semibold : .regular))
                    .monospacedDigit()
                    .foregroundStyle(effect.leftMinor < 0 ? Palette.deny : Palette.ink3)
                    .multilineTextAlignment(.center)
                    .padding(.top, 2)
            }
            SlipRule().padding(.top, 16)
            line("Store") {
                TextField("Optional", text: $merchant)
                    .multilineTextAlignment(valueSide)
                    .foregroundStyle(Palette.ink)
                    .focused($focus, equals: .merchant)
                    .submitLabel(.done)
                    .onSubmit { focus = nil }
                    .accessibilityLabel("Store or vendor")
            }
            if !me.categories.isEmpty {
                line("Category") { categoryMenu }
            }
            if intent == .log {
                line("When") {
                    DatePicker("When", selection: $spentOn, in: ...Date.now, displayedComponents: .date).labelsHidden()
                }
            }
            line("Note") {
                TextField("Optional", text: $note, axis: .vertical)
                    .multilineTextAlignment(valueSide)
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1...4)
                    .focused($focus, equals: .note)
                    .accessibilityLabel("Note")
            }
            SlipRule()
            Group {
                if intent == .log {
                    Text("Already bought. Your approval rules still apply.")
                        .font(Typeface.body(14))
                        .foregroundStyle(Palette.ink3)
                        .multilineTextAlignment(.center)
                        .padding(.vertical, 16)
                } else {
                    StampSpace().padding(.vertical, 20)
                }
            }
            .padding(.bottom, 9)
        }
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity)
        .background {
            SlipShape()
                .fill(Palette.surface)
                .stroke(Palette.hairline, lineWidth: 1)
                .shadow(color: .black.opacity(0.08), radius: 12, y: 6)
        }
        // Handed over: it leaves by the top, as the sheet closes behind it.
        .offset(y: sent ? -900 : 0)
        .rotationEffect(.degrees(sent ? 4 : 0))
    }

    private func line<V: View>(_ label: String, @ViewBuilder _ value: () -> V) -> some View {
        // At the largest sizes the value goes under its label, not squeezed beside it.
        let stacked = typeSize.isAccessibilitySize
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 16))
        return layout {
            Text(label).foregroundStyle(Palette.ink3).lineLimit(1).accessibilityHidden(true)
            if !stacked { Spacer(minLength: 0) }
            value()
        }
        .font(Typeface.body(17))
        .padding(.vertical, stacked ? 10 : 0)
        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
    }

    private var category: Me.Category? { me.categories.first { $0.id == categoryId } }

    private var categoryMenu: some View {
        Menu {
            Picker("Category", selection: $categoryId) {
                Text("None").tag(String?.none)
                ForEach(me.categories) { c in
                    Text([c.icon, c.name].compactMap { $0 }.joined(separator: " ")).tag(Optional(c.id))
                }
            }
        } label: {
            GlassMenuLabel(category.map { [$0.icon, $0.name].compactMap { $0 }.joined(separator: " ") } ?? "Choose")
                .lineLimit(1)
        }
        .menuStyle(.button)
        .buttonStyle(.glass)
        .accessibilityLabel("Category")
        .accessibilityValue(category?.name ?? "None")
        .sensoryFeedback(.selection, trigger: categoryId)
    }

    /// What can be clipped to the slip: a photo, a place.
    private var extras: some View {
        VStack(alignment: .leading, spacing: 14) {
            photoRow
            if me.workspace.locationEnabled == true {
                Toggle(isOn: $pinHere) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Pin where I am").foregroundStyle(Palette.ink)
                        Text(location.status)
                            .font(Typeface.body(13))
                            .foregroundStyle(Palette.ink3)
                    }
                }
                .font(Typeface.body(17))
                .tint(accent)
                .onChange(of: pinHere) { _, on in if on { location.start() } }
            }
        }
    }

    /// While you write, what you usually buy; when you've stopped, the way out.
    @ViewBuilder
    private var bottomBar: some View {
        switch focus {
        case .amount, .item, .merchant:
            UsualsStrip(usuals: suggestions, currency: me.workspace.currency, onSay: say, onPick: use)
        case .note, .describe:
            EmptyView()
        case nil:
            Button { Task { await submit() } } label: {
                HStack(spacing: 10) {
                    if busy { ProgressView().tint(Palette.paper) }
                    Text(submitLabel)
                }
            }
            .buttonStyle(InkButtonStyle())
            .disabled(busy || !canSubmit)
            .opacity(canSubmit ? 1 : 0.5)
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
        }
    }

    // MARK: what it already knows

    private var suggestions: [Usual] {
        let typed = (focus == .merchant ? merchant : itemName).trimmingCharacters(in: .whitespaces)
        return Array(usuals.filter { $0.matches(typed) && $0.id != Usual.key(itemName, Self.filled(merchant)) }.prefix(8))
    }

    /// Only this month's budgets are known, so a purchase dated earlier says nothing.
    private var effect: BudgetEffect? {
        guard intent == .request || Calendar.current.isDate(spentOn, equalTo: .now, toGranularity: .month) else { return nil }
        return BudgetEffect(month, categoryId: categoryId, minor: amountMinor ?? 0)
    }

    /// Both are extras: the slip works the same without them.
    private func loadHelp() async {
        guard let api = session.api else { return }
        async let page: LedgerPage? = try? api.get("ledger", query: [URLQueryItem(name: "limit", value: "100")])
        async let activity: Activity? = try? api.get("activity", query: [URLQueryItem(name: "period", value: "month")])
        usuals = Usual.from(await page?.entries ?? [])
        month = await activity
    }

    private func say() {
        saying = true
        focus = .describe
    }

    private func use(_ u: Usual) {
        itemName = u.itemName
        merchant = u.merchantName ?? ""
        categoryId = me.categories.first { $0.id == u.category?.id }?.id
        // What you've typed stands; otherwise it's what it cost last time.
        if amountMinor ?? 0 <= 0 { amount = MoneyField.decimal(u.amountMinor, me.workspace.currency) }
        Haptics.tap()
        focus = nil
    }

    private static func filled(_ s: String) -> String? {
        let t = s.trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? nil : t
    }

    private var currencySymbol: String {
        Format.money(0, me.workspace.currency).filter { !$0.isNumber && $0 != "." && $0 != "," && !$0.isWhitespace }
    }

    /// Type or dictate it in one go — "23 on lunch at Chipotle" — and the
    /// fields fill themselves. The server's own parser; nothing is saved.
    private var describeLine: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Image(systemName: "sparkles").foregroundStyle(accent)
                TextField("Say it: “23 on lunch at Chipotle”", text: $describeText)
                    .font(Typeface.body(16))
                    .foregroundStyle(Palette.ink)
                    .focused($focus, equals: .describe)
                    .submitLabel(.go)
                    .onSubmit { Task { await parseDescription() } }
                if parsing {
                    ProgressView()
                } else if !describeText.trimmingCharacters(in: .whitespaces).isEmpty {
                    Button("Fill in") { Task { await parseDescription() } }
                        .font(Typeface.body(15, .semibold))
                        .tint(accent)
                }
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 46)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Palette.surface))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Palette.hairline))
            if let describeNote {
                Text(describeNote).font(Typeface.body(13)).foregroundStyle(Palette.ink3)
            }
        }
    }

    private func parseDescription() async {
        let text = describeText.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty, !parsing, let api = session.api else { return }
        parsing = true
        defer { parsing = false }
        do {
            let d: ParsedPurchase = try await api.post("purchases/parse", body: ["text": text])
            if d.empty == true || (d.amount == nil && d.itemName == nil && d.merchantName == nil) {
                describeNote = "Couldn't make anything out of that. Try “23 on lunch at Chipotle”."
                return
            }
            if let a = d.amount { amount = a }
            if let i = d.itemName { itemName = i }
            if let m = d.merchantName { merchant = m }
            if let day = d.spentAt, let date = me.date(ymd: day) { spentOn = date }
            if let c = d.categoryId, me.categories.contains(where: { $0.id == c }) { categoryId = c }
            describeNote = "Filled in. Check it over before you save."
            Haptics.success()
            focus = nil
        } catch {
            describeNote = "Couldn't reach Harmony just now. Fill the fields in below."
        }
    }

    private var amountField: some View {
        // The longer the figure, the smaller it's written, so it stays on the slip.
        let size: CGFloat = amount.count <= 7 ? 56 : amount.count <= 9 ? 42 : 30
        return HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(currencySymbol)
                .font(Typeface.display(size * 0.6))
                .foregroundStyle(Palette.ink3)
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
                .overlay(alignment: .leading) { amountEntry(size).padding(.trailing, -12) }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .onTapGesture { focus = .amount }
    }

    private func amountEntry(_ size: CGFloat) -> some View {
        TextField("0.00", text: $amount)
            .font(Typeface.display(size))
            .monospacedDigit()
            .foregroundStyle(Palette.ink)
            .keyboardType(.decimalPad)
            .focused($focus, equals: .amount)
            .onChange(of: amount) { _, v in
                let clean = Self.sanitize(v)
                if clean != v { amount = clean }
            }
            .accessibilityLabel("Amount")
    }

    private var photoRow: some View {
        HStack(spacing: 12) {
            if let photo {
                Image(uiImage: photo)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 72, height: 72)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(alignment: .topTrailing) {
                        Button { self.photo = nil; pickedItem = nil } label: {
                            Image(systemName: "xmark.circle.fill")
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(.white, .black.opacity(0.6))
                        }
                        .offset(x: 6, y: -6)
                        .accessibilityLabel("Remove photo")
                    }
            }
            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                Button { showCamera = true } label: {
                    Label(photo == nil ? "Take a photo" : "Retake", systemImage: "camera")
                }
                .buttonStyle(OutlineButtonStyle())
            }
            PhotosPicker(selection: $pickedItem, matching: .images) {
                Label(photo == nil ? "Add a photo" : "Replace", systemImage: "photo.on.rectangle")
            }
            .buttonStyle(OutlineButtonStyle())
        }
        .font(Typeface.body(16, .medium))
    }

    // MARK: logic

    private var canSubmit: Bool {
        !itemName.trimmingCharacters(in: .whitespaces).isEmpty && (Decimal(string: amount) ?? 0) > 0
    }

    private var amountMinor: Int? {
        Decimal(string: amount).map { NSDecimalNumber(decimal: $0 * pow(10, Self.fractionDigits(me.workspace.currency))).intValue }
    }

    private var submitLabel: String {
        let money = amountMinor.flatMap { $0 > 0 ? Format.money($0, me.workspace.currency) : nil }
        switch (intent, money) {
        case (.log, let m?): return "Log \(m)"
        case (.request, let m?): return "Ask for \(m)"
        case (.log, nil): return "Log it"
        case (.request, nil): return "Ask"
        }
    }

    /// Digits and one decimal point, at most two places — what a person types for money.
    static func sanitize(_ s: String) -> String {
        var out = ""
        var seenDot = false
        var decimals = 0
        for ch in s.replacingOccurrences(of: ",", with: ".") {
            if ch.isNumber {
                if seenDot { if decimals >= 2 { continue }; decimals += 1 }
                out.append(ch)
            } else if ch == ".", !seenDot {
                seenDot = true
                out.append(out.isEmpty ? "0." : ".")
            }
        }
        return out
    }

    static func fractionDigits(_ currency: String) -> Int {
        let f = NumberFormatter()
        f.numberStyle = .currency
        f.currencyCode = currency
        return f.maximumFractionDigits
    }

    private func loadPicked(_ item: PhotosPickerItem?) async {
        guard let item, let data = try? await item.loadTransferable(type: Data.self),
              let img = UIImage(data: data) else { return }
        photo = img
    }

    private func submit() async {
        guard let api = session.api, canSubmit, !busy else { return }
        focus = nil
        busy = true
        errorText = nil
        // Stays busy once it's saved: a tap while the sheet closes would log it twice.

        let trimmed = { (s: String) -> String? in
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? nil : t
        }
        var place: NewPurchase.Place?
        if pinHere, let c = await location.coordinate() {
            place = .init(lat: c.latitude, lng: c.longitude, label: trimmed(merchant))
        }
        let isToday = Calendar.current.isDateInToday(spentOn)
        let body = NewPurchase(
            intent: intent,
            itemName: trimmed(itemName) ?? "",
            amount: amount,
            categoryId: categoryId,
            merchantName: trimmed(merchant),
            note: trimmed(note),
            spentOn: intent == .log && !isToday ? Self.calDate(spentOn) : nil,
            place: place)
        do {
            let made: Created = try await api.post("purchases", json: body)
            if let photo, let jpeg = Self.jpeg(photo) {
                // The purchase exists either way; a failed photo isn't worth losing it over.
                try? await api.put("purchases/\(made.id)/photo", data: jpeg, contentType: "image/jpeg")
            }
            created += 1
            if !still {
                withAnimation(.easeIn(duration: 0.32)) { sent = true }
                try? await Task.sleep(for: .milliseconds(260))
            }
            onCreated(made)
            dismiss()
        } catch {
            busy = false
            session.handle(error)
            errorText = error.localizedDescription
        }
    }

    static func calDate(_ d: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }

    /// Downscaled to 2048 px on the long edge; the server makes its own copies anyway.
    static func jpeg(_ image: UIImage) -> Data? {
        let maxEdge: CGFloat = 2048
        let size = image.size
        let scale = min(1, maxEdge / max(size.width, size.height))
        let target = CGSize(width: size.width * scale, height: size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let resized = UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
        return resized.jpegData(compressionQuality: 0.8)
    }
}

/// The phone's position, once, when asked. Nothing is tracked in the background.
@Observable
final class OneShotLocation {
    private(set) var status = "Rounded to about 100 m"
    private var task: Task<CLLocationCoordinate2D?, Never>?

    func start() {
        guard task == nil else { return }
        status = "Finding you…"
        task = Task {
            let session = CLServiceSession(authorization: .whenInUse)
            defer { _ = session }
            do {
                for try await update in CLLocationUpdate.liveUpdates() {
                    if update.authorizationDenied || update.authorizationDeniedGlobally {
                        status = "Location is off for Ledger in Settings"
                        return nil
                    }
                    if let loc = update.location, loc.horizontalAccuracy <= 200 {
                        status = "Found · rounded to about 100 m"
                        return loc.coordinate
                    }
                }
            } catch {}
            status = "Couldn't find you"
            return nil
        }
    }

    func coordinate() async -> CLLocationCoordinate2D? {
        if task == nil { start() }
        return await task?.value
    }
}

/// The system camera, for a receipt or the thing itself.
struct CameraPicker: UIViewControllerRepresentable {
    @Binding var image: UIImage?
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CameraPicker
        init(_ parent: CameraPicker) { self.parent = parent }

        func imagePickerController(
            _ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            parent.image = info[.originalImage] as? UIImage
            parent.dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.dismiss()
        }
    }
}

nonisolated struct ParsedPurchase: Decodable, Sendable {
    let empty: Bool?
    let amount: String?
    let itemName: String?
    let merchantName: String?
    let spentAt: String?
    let categoryId: String?
}
