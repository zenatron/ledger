import SwiftUI

/// What a web page's action hands back through the API: `{ ok, data }`.
nonisolated struct PageResult<T: Decodable & Sendable>: Decodable, Sendable {
    let ok: Bool
    let data: T?
}

/// For actions whose result nobody reads.
nonisolated struct Ignored: Decodable, Sendable {
    init(from decoder: Decoder) throws {}
}

extension APIClient {
    /// Run one of a settings page's actions and decode what it returns.
    @discardableResult
    func page<T: Decodable & Sendable>(_ path: String, _ action: String, fields: [String: FormValue] = [:],
                                       as: T.Type = Ignored.self) async throws -> T? {
        let r: PageResult<T> = try await post(path, json: FormAction(action: action, fields: fields))
        return r.data
    }
}

nonisolated private struct FormEnvelope<D: Decodable>: Decodable {
    struct E: Decodable { let data: D? }
    let error: E
}

extension Error {
    /// The phone signed in before settings could be managed from it.
    var needsAdminScope: Bool {
        if case APIError.rejected(let m)? = self as? APIError { return m.contains("\"admin\" scope") }
        return false
    }

    /// What a turned-down form sent back, decoded.
    func formData<T: Decodable>(_ type: T.Type) -> T? {
        guard case APIError.form(_, let data)? = self as? APIError else { return nil }
        return (try? JSONDecoder().decode(FormEnvelope<T>.self, from: data))?.error.data
    }
}

/// Said instead of a screen when this phone's sign-in is older than managing
/// settings from the app. Signing in again takes a few seconds.
struct NeedsAdminView: View {
    @Environment(Session.self) private var session

    var body: some View {
        VStack(spacing: 14) {
            Miniature(name: "lock", size: 110)
            Text("Sign in again to manage this here")
                .font(Typeface.body(18, .semibold))
                .foregroundStyle(Palette.ink)
                .multilineTextAlignment(.center)
            Text("This phone signed in before settings could be changed from the app. Signing in again gives it that permission; nothing else changes.")
                .font(Typeface.body(15))
                .foregroundStyle(Palette.ink3)
                .multilineTextAlignment(.center)
            Button("Sign in again") { Task { await session.signOut() } }
                .buttonStyle(InkButtonStyle())
                .padding(.top, 6)
        }
        .padding(24)
        .frame(maxWidth: .infinity)
    }
}

/// A screen's loading, its refusal, or its content, said the same way everywhere.
struct LoadGate<Value, Content: View>: View {
    let value: Value?
    let error: Error?
    @ViewBuilder var content: (Value) -> Content

    var body: some View {
        if let value {
            content(value)
        } else if let error, error.needsAdminScope {
            NeedsAdminView()
        } else if let error {
            Text(error.localizedDescription)
                .font(Typeface.body(16))
                .foregroundStyle(Palette.ink3)
                .frame(maxWidth: .infinity)
                .padding(.top, 40)
        } else {
            ProgressView().frame(maxWidth: .infinity).padding(.top, 60)
        }
    }
}

/// A numeric setting: label, what it means, and a stepper.
struct NumberSetting: View {
    let title: String
    let hint: String
    @Binding var value: Int
    let range: ClosedRange<Int>
    var step = 1
    var unit: (Int) -> String = { "\($0)" }
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Stepper(value: $value, in: range, step: step) {
                let row = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout())
                row {
                    Text(title).foregroundStyle(Palette.ink)
                    if !textSize.isAccessibilitySize { Spacer() }
                    // A counter's window: the drum turns as you step.
                    Text(unit(value))
                        .font(Typeface.display(16, relativeTo: .body))
                        .monospacedDigit()
                        .lineLimit(1)
                        .fixedSize()
                        .foregroundStyle(Color(red: 0.97, green: 0.94, blue: 0.86))
                        .contentTransition(.numericText(value: Double(value)))
                        .animation(still ? nil : .easeOut(duration: 0.15), value: value)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(LinearGradient(colors: [Color(white: 0.08), Color(red: 0.26, green: 0.21, blue: 0.16), Color(white: 0.1)],
                                                 startPoint: .top, endPoint: .bottom)))
                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Color(red: 0.72, green: 0.55, blue: 0.25), lineWidth: 1.5))
                }
                .font(Typeface.body(17))
            }
            Text(hint).font(Typeface.body(13)).foregroundStyle(Palette.ink3)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}

/// A switch with its explanation, in a card row.
struct SwitchRow: View {
    let title: String
    let hint: String
    @Binding var isOn: Bool
    var disabled = false
    @Environment(\.ledgerAccent) private var accent

    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Typeface.body(17)).foregroundStyle(Palette.ink)
                Text(hint).font(Typeface.body(13)).foregroundStyle(Palette.ink3).fixedSize(horizontal: false, vertical: true)
            }
        }
        .tint(accent)
        .disabled(disabled)
        .opacity(disabled ? 0.55 : 1)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}

extension APIClient {
    /// A workspace switch (owner-only) or one of the member's own.
    func setFlag(_ scope: String, _ flag: String, _ value: Bool) async throws {
        struct Body: Encodable { let scope: String; let flag: String; let value: Bool }
        let _: ActionOK = try await post("admin/flags", json: Body(scope: scope, flag: flag, value: value))
    }

    func setPref(_ pref: String, _ value: String) async throws {
        struct Body: Encodable { let scope = "pref"; let pref: String; let value: String }
        let _: ActionOK = try await post("admin/flags", json: Body(pref: pref, value: value))
    }
}
