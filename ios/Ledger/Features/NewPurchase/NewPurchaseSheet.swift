import CoreLocation
import PhotosUI
import SwiftUI

/// Log what you bought, or ask before buying. One sheet, two intents — the
/// server's approval policy decides where each one lands, exactly as on the web.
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
    @FocusState private var focus: Field?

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

                    Text(intent == .log ? "Already bought it. Recorded now, or sent for approval if your rules say so."
                                        : "Not bought yet. Goes to your approver before you spend it.")
                        .font(Typeface.body(14))
                        .foregroundStyle(Palette.ink3)
                        .padding(.top, 10)

                    describeLine.padding(.top, 16)

                    amountField.padding(.top, 12)

                    field("What was it?", text: $itemName, focus: .item)
                        .padding(.top, 8)

                    if !me.categories.isEmpty {
                        Overline(text: "Category").padding(.top, 24).padding(.bottom, 10)
                        categoryChips
                    }

                    Overline(text: "Details").padding(.top, 24).padding(.bottom, 4)
                    Rule()
                    field("Store or vendor", text: $merchant, focus: .merchant, inline: true)
                    if intent == .log {
                        HStack {
                            Text("When").foregroundStyle(Palette.ink3)
                            Spacer()
                            DatePicker("When", selection: $spentOn, in: ...Date.now, displayedComponents: .date)
                                .labelsHidden()
                        }
                        .font(Typeface.body(17))
                        .padding(.vertical, 8)
                        Rule()
                    }
                    if me.workspace.locationEnabled == true {
                        Toggle(isOn: $pinHere) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Pin where I am").foregroundStyle(Palette.ink)
                                Text(location.status)
                                    .font(Typeface.body(13))
                                    .foregroundStyle(Palette.ink4)
                            }
                        }
                        .font(Typeface.body(17))
                        .tint(accent)
                        .padding(.vertical, 10)
                        .onChange(of: pinHere) { _, on in if on { location.start() } }
                        Rule()
                    }
                    TextField("Note", text: $note, axis: .vertical)
                        .font(Typeface.body(17))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1...4)
                        .focused($focus, equals: .note)
                        .padding(.vertical, 14)
                    Rule()

                    photoRow.padding(.top, 20)

                    if let errorText {
                        Text(errorText)
                            .font(Typeface.body(15))
                            .foregroundStyle(Palette.deny)
                            .padding(.top, 16)
                    }

                    Button {
                        Task { await submit() }
                    } label: {
                        HStack(spacing: 10) {
                            if busy { ProgressView().tint(Palette.paper) }
                            Text(submitLabel)
                        }
                    }
                    .buttonStyle(InkButtonStyle())
                    .disabled(busy || !canSubmit)
                    .opacity(canSubmit ? 1 : 0.5)
                    .padding(.top, 24)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 32)
            }
            .scrollDismissesKeyboard(.immediately)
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
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(currencySymbol)
                .font(Typeface.display(40))
                .foregroundStyle(Palette.ink3)
            TextField("0.00", text: $amount)
                .font(Typeface.display(56))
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
    }

    private func field(_ placeholder: String, text: Binding<String>, focus f: Field, inline: Bool = false) -> some View {
        VStack(spacing: 0) {
            TextField(placeholder, text: text)
                .font(Typeface.body(inline ? 17 : 22, inline ? .regular : .medium))
                .foregroundStyle(Palette.ink)
                .focused($focus, equals: f)
                .submitLabel(f == .item ? .next : .done)
                .onSubmit { focus = f == .item ? .merchant : nil }
                .padding(.vertical, 14)
            Rule()
        }
    }

    private var categoryChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(me.categories) { c in
                    let on = categoryId == c.id
                    Button {
                        categoryId = on ? nil : c.id
                        focus = nil
                    } label: {
                        HStack(spacing: 6) {
                            if let icon = c.icon { Text(icon) }
                            Text(c.name)
                        }
                        .font(Typeface.body(15, on ? .semibold : .regular))
                        .foregroundStyle(on ? Palette.paper : Palette.ink)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 40)
                        .background(Capsule().fill(on ? Palette.ink : Palette.surface))
                        .overlay(Capsule().strokeBorder(on ? .clear : Palette.hairlineStrong, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(.horizontal, 20)
        }
        .padding(.horizontal, -20)
        .sensoryFeedback(.selection, trigger: categoryId)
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
                Label(photo == nil ? "Choose" : "Replace", systemImage: "photo.on.rectangle")
            }
            .buttonStyle(OutlineButtonStyle())
        }
        .font(Typeface.body(16, .medium))
    }

    // MARK: logic

    private var canSubmit: Bool {
        !itemName.trimmingCharacters(in: .whitespaces).isEmpty && (Decimal(string: amount) ?? 0) > 0
    }

    private var submitLabel: String {
        let money = (Decimal(string: amount)).flatMap { d -> String? in
            guard d > 0 else { return nil }
            let digits = Self.fractionDigits(me.workspace.currency)
            let minor = NSDecimalNumber(decimal: d * pow(10, digits)).intValue
            return Format.money(minor, me.workspace.currency)
        }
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
        defer { busy = false }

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
            onCreated(made)
            dismiss()
        } catch {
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
