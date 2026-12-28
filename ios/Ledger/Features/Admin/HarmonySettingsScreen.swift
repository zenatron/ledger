import SwiftUI

/// Settings → Harmony: how you read Safe to Spend (yours alone), the
/// workspace's features (bill reading, barcodes, places), and the optional AI
/// model — off, a model on your own machine, or an external provider.
struct HarmonySettingsScreen: View {
    @Environment(Session.self) private var session
    @Environment(\.ledgerAccent) private var accent
    @State private var page: HarmonySettingsPage?
    @State private var loadError: Error?
    @State private var errorText: String?

    // The model form: one unsaved form, written only by Save.
    @State private var mode = "off"
    @State private var endpoint = ""
    @State private var model = ""
    @State private var apiKey = ""
    @State private var testing = false
    @State private var testResult: ModelTest?
    @State private var saving = false
    @State private var saved = 0

    var body: some View {
        ScrollView {
            LoadGate(value: page, error: loadError) { p in content(p) }
                .padding(20)
        }
        .paperBackground()
        .navigationTitle("Harmony")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .sensoryFeedback(.success, trigger: saved)
    }

    @ViewBuilder
    private func content(_ p: HarmonySettingsPage) -> some View {
        VStack(alignment: .leading, spacing: 24) {
            bird(on: p.config.mode != "off")

            group("Safe to Spend", "How you read the headline. Yours alone: nobody else's setting changes.") {
                VStack(alignment: .leading, spacing: 8) {
                    Picker("Show it", selection: Binding(get: { p.safeToSpendDisplay }, set: { v in Task { await setDisplay(v) } })) {
                        Text("Shown").tag("shown")
                        Text("Masked").tag("masked")
                        Text("Off").tag("off")
                    }
                    .pickerStyle(.segmented)
                    Text(displayHint(p.safeToSpendDisplay)).font(Typeface.body(13)).foregroundStyle(Palette.ink3)
                }
                .padding(16)
                SwitchRow(title: "The months after",
                          hint: "Project the next few months from your recurring income, bills, and bucket accruals. Shown inside the breakdown.",
                          isOn: Binding(get: { p.showRunwayMonths }, set: { on in Task { await flag("member", "showRunwayMonths", on) } }))
            }

            group("Features", p.isOwner ? "For everyone in the workspace." : "For everyone in the workspace. Only an owner can change them.") {
                SwitchRow(title: "Read a bill or receipt",
                          hint: "Extracts text from a PDF or image. AI can help with unclear amounts, and nothing lands without you checking it.",
                          isOn: Binding(get: { p.billImportEnabled }, set: { on in Task { await flag("workspace", "billImportEnabled", on) } }),
                          disabled: !p.isOwner)
                SwitchRow(title: "Scan a barcode",
                          hint: p.barcodeConfigured ? "Point the camera at a barcode to capture the product and look up its name."
                                                    : "Needs a barcode lookup address set on the server (BARCODE_LOOKUP_URL).",
                          isOn: Binding(get: { p.barcodeEnabled }, set: { on in Task { await flag("workspace", "barcodeEnabled", on) } }),
                          disabled: !p.isOwner || (!p.barcodeConfigured && !p.barcodeEnabled))
                SwitchRow(title: "Places",
                          hint: "Attach a place to a purchase and see where the money goes on a map. Pins are rounded to about 110 m before they're stored.",
                          isOn: Binding(get: { p.locationEnabled }, set: { on in Task { await flag("workspace", "locationEnabled", on) } }),
                          disabled: !p.isOwner)
            }

            if p.isOwner { modelForm(p) }

            if let errorText {
                Text(errorText).font(Typeface.body(14)).foregroundStyle(Palette.deny)
            }
        }
    }

    /// Awake when a model is helping, asleep when it isn't, as saved.
    private func bird(on: Bool) -> some View {
        VStack(spacing: 4) {
            HarmonyBird(mood: on ? .idle : .asleep)
                .id(on)
                .frame(width: 170, height: 170)
                .padding(.top, -20)
            Text(on ? "AI assistance is on" : "AI assistance is off")
                .font(Typeface.display(22, relativeTo: .title3))
                .foregroundStyle(Palette.ink)
            Text(on ? "A model helps with questions and changes." : "Harmony still answers, from your own figures.")
                .font(Typeface.body(14))
                .foregroundStyle(Palette.ink3)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private func modelForm(_ p: HarmonySettingsPage) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Overline(text: "AI assistance").padding(.horizontal, 4)
            Text("Without a model, Harmony works on plain arithmetic and pattern matching. With one, it can answer more kinds of question, look things up and get changes ready. It reads figures from the ledger, and nothing changes until you confirm.")
                .font(Typeface.body(13))
                .foregroundStyle(Palette.ink3)
                .padding(.horizontal, 4)
            Picker("Model", selection: $mode) {
                Text("Off").tag("off")
                Text("Your own").tag("local")
                Text("External").tag("external")
            }
            .pickerStyle(.segmented)
            Text(modeHint).font(Typeface.body(13)).foregroundStyle(Palette.ink3)

            if mode != "off" {
                CardStack {
                    field("Endpoint", text: $endpoint, placeholder: mode == "local" ? "http://ollama.local:11434" : "https://api.example.com/v1")
                    VStack(alignment: .leading, spacing: 6) {
                        field("Model", text: $model, placeholder: mode == "local" ? "Connect to list models" : "gpt-4o-mini")
                        if let models = testResult?.models, !models.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(models, id: \.self) { m in
                                        Button(m) { model = m }
                                            .font(Typeface.body(14, model == m ? .semibold : .regular))
                                            .foregroundStyle(model == m ? Palette.paper : Palette.ink)
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 6)
                                            .background(Capsule().fill(model == m ? Palette.ink : Palette.surface2))
                                    }
                                }
                                .padding(.horizontal, 16)
                            }
                            .padding(.bottom, 10)
                        }
                    }
                    if mode == "external" {
                        VStack(alignment: .leading, spacing: 0) {
                            HStack {
                                Text("API key").foregroundStyle(Palette.ink3).frame(width: 90, alignment: .leading)
                                SecureField(p.config.apiKeySet ? "Saved; leave blank to keep it" : "Paste the key", text: $apiKey)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                            }
                            .font(Typeface.body(17))
                            .padding(.horizontal, 16)
                            .padding(.vertical, 14)
                        }
                    }
                }
                HStack(spacing: 12) {
                    Button { Task { await test() } } label: {
                        HStack(spacing: 6) {
                            if testing { ProgressView() }
                            Text(mode == "local" ? "Connect" : "Test")
                        }
                    }
                    .buttonStyle(OutlineButtonStyle())
                    .font(Typeface.body(16, .semibold))
                    .disabled(testing)
                    if let t = testResult {
                        Label(t.detail ?? (t.ok ? "Working." : "Didn't work."), systemImage: t.ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                            .font(Typeface.body(14))
                            .foregroundStyle(t.ok ? Palette.approve : Palette.deny)
                    }
                }
            }
            SubmitButton(title: "Save", busy: saving, enabled: true) { Task { await save() } }
                .padding(.top, 6)
        }
    }

    private var modeHint: String {
        switch mode {
        case "local": "A model on your own machine over the Ollama API. Nothing leaves your server."
        case "external": "Any OpenAI-compatible API. Your questions, and the ledger details needed to answer them, are processed by a third party, so use this only if you're comfortable with that trade."
        default: "Off. Harmony uses its own deterministic parsing, and no model is called."
        }
    }

    private func displayHint(_ mode: String) -> String {
        switch mode {
        case "masked": "The digits read as dots until you tap. They hide again next time you open the app."
        case "off": "No Safe to Spend headline at all."
        default: "The figure is on screen whenever the ledger is."
        }
    }

    private func group<C: View>(_ title: String, _ intro: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Overline(text: title).padding(.horizontal, 4)
            Text(intro).font(Typeface.body(13)).foregroundStyle(Palette.ink3).padding(.horizontal, 4)
            CardStack { content() }
        }
    }

    private func field(_ label: String, text: Binding<String>, placeholder: String) -> some View {
        HStack {
            Text(label).foregroundStyle(Palette.ink3).frame(width: 90, alignment: .leading)
            TextField(placeholder, text: text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(label == "Endpoint" ? .URL : .default)
        }
        .font(Typeface.body(17))
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
    }

    private var modelFields: [String: FormValue] {
        ["mode": .one(mode), "endpoint": .one(endpoint), "model": .one(model), "apiKey": .one(apiKey)]
    }

    private func load() async {
        guard let api = session.api else { return }
        do {
            let p: HarmonySettingsPage = try await api.get("admin/intelligence")
            if page == nil {
                mode = p.config.mode
                endpoint = p.config.endpoint
                model = p.config.model
            }
            page = p
            loadError = nil
        } catch {
            session.handle(error)
            loadError = error
        }
    }

    private func flag(_ scope: String, _ name: String, _ on: Bool) async {
        guard let api = session.api else { return }
        do {
            try await api.setFlag(scope, name, on)
            errorText = nil
            Haptics.selection()
            await load()
            await session.refreshMe()
        } catch {
            session.handle(error)
            errorText = error.localizedDescription
        }
    }

    private func setDisplay(_ value: String) async {
        guard let api = session.api else { return }
        do {
            try await api.setPref("safeToSpendDisplay", value)
            errorText = nil
            Haptics.selection()
            await load()
        } catch {
            session.handle(error)
            errorText = error.localizedDescription
        }
    }

    private func test() async {
        guard let api = session.api else { return }
        testing = true
        defer { testing = false }
        do {
            testResult = try await api.page("admin/intelligence", "test", fields: modelFields, as: ModelTestResult.self)?.test
            errorText = nil
        } catch {
            session.handle(error)
            testResult = ModelTest(ok: false, detail: error.localizedDescription, models: nil)
        }
    }

    private func save() async {
        guard let api = session.api else { return }
        saving = true
        defer { saving = false }
        do {
            try await api.page("admin/intelligence", "save", fields: modelFields)
            apiKey = ""
            errorText = nil
            saved += 1
            await load()
        } catch {
            session.handle(error)
            errorText = error.localizedDescription
        }
    }
}

nonisolated struct ModelTest: Decodable, Sendable {
    let ok: Bool
    let detail: String?
    let models: [String]?

    init(ok: Bool, detail: String?, models: [String]?) {
        self.ok = ok
        self.detail = detail
        self.models = models
    }

    private struct Entry: Decodable { let name: String }
    private enum Keys: String, CodingKey { case ok, detail, models }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        ok = try c.decode(Bool.self, forKey: .ok)
        detail = try c.decodeIfPresent(String.self, forKey: .detail)
        models = try c.decodeIfPresent([Entry].self, forKey: .models)?.map(\.name)
    }
}

nonisolated struct ModelTestResult: Decodable, Sendable {
    let test: ModelTest?
}

nonisolated struct HarmonySettingsPage: Decodable, Sendable {
    struct Config: Decodable, Sendable {
        let mode: String
        let endpoint: String
        let model: String
        let apiKeySet: Bool
    }
    let isOwner: Bool
    let safeToSpendDisplay: String
    let showRunwayMonths: Bool
    let billImportEnabled: Bool
    let barcodeEnabled: Bool
    let barcodeConfigured: Bool
    let locationEnabled: Bool
    let config: Config
}
