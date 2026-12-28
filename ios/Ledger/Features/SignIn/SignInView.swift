import AuthenticationServices
import SwiftUI

/// First launch: say where your Ledger server is, then sign in there.
struct SignInView: View {
    @Environment(Session.self) private var session
    @Environment(\.webAuthenticationSession) private var webAuth
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var server = ""
    @State private var busy = false
    @State private var errorText: String?
    @FocusState private var fieldFocused: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                SignInScene(busy: busy)
                    // Steps back while typing, so what's under the field stays in view.
                    .frame(height: typeSize.isAccessibilitySize ? (fieldFocused ? 0 : 190) : fieldFocused ? 130 : 300)
                    .animation(.easeOut(duration: 0.25), value: fieldFocused)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 8)
                Text("Ledger")
                    .font(Typeface.display(64))
                    .foregroundStyle(Palette.ink)
                    .padding(.top, -6)
                    .accessibilityAddTraits(.isHeader)
                Text("Your household's money, kept on your own server.")
                    .font(Typeface.body(18))
                    .foregroundStyle(Palette.ink3)
                    .padding(.top, 8)

                Overline(text: "Your server")
                    .padding(.top, 28)
                    .padding(.bottom, 8)
                TextField("ledger.example.com", text: $server)
                    .font(Typeface.body(18))
                    .foregroundStyle(Palette.ink)
                    .keyboardType(.URL)
                    .textContentType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.go)
                    .focused($fieldFocused)
                    .onSubmit { Task { await signIn() } }
                    .padding(.horizontal, 16)
                    .frame(minHeight: 54)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Palette.surface))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(Palette.hairlineStrong, lineWidth: 1)
                    )

                if server.lowercased().hasPrefix("http://") {
                    Label("Not encrypted. Use http only for a server on your own network.", systemImage: "lock.open")
                        .font(Typeface.body(14))
                        .foregroundStyle(Palette.pending)
                        .padding(.top, 10)
                }

                if session.tokenLeftBehind {
                    Text("Signed out here, but your server couldn't be told. To cancel this phone's access, revoke it on the web under Settings → API.")
                        .font(Typeface.body(15))
                        .foregroundStyle(Palette.pending)
                        .padding(.top, 10)
                }

                if let errorText {
                    Text(errorText)
                        .font(Typeface.body(15))
                        .foregroundStyle(Palette.deny)
                        .padding(.top, 10)
                }

                Button {
                    Task { await signIn() }
                } label: {
                    HStack(spacing: 10) {
                        if busy { ProgressView().tint(Palette.paper) }
                        Text(busy ? "Signing in…" : "Sign in")
                    }
                }
                .buttonStyle(InkButtonStyle())
                .disabled(busy || server.trimmingCharacters(in: .whitespaces).isEmpty)
                .padding(.top, 24)

                Text("You'll sign in on your server's page with your passkey, as you do on the web. The app then holds a token you can revoke under Settings → API.")
                    .font(Typeface.body(14))
                    .foregroundStyle(Palette.ink3)
                    .padding(.top, 16)
            }
            .padding(.horizontal, 24)
        }
        .scrollDismissesKeyboard(.interactively)
        .paperBackground()
        .onAppear { if server.isEmpty { server = session.lastServer } }
    }

    private func signIn() async {
        guard !busy, let base = Self.normalize(server) else {
            errorText = "That doesn't look like a web address."
            return
        }
        fieldFocused = false
        busy = true
        errorText = nil
        defer { busy = false }
        do {
            try await Self.checkReachable(base)
            let flow = SignInFlow(server: base)
            let callback = try await webAuth.authenticate(
                using: flow.authorizeURL,
                callback: .customScheme(SignInFlow.callbackScheme),
                preferredBrowserSession: .shared,
                additionalHeaderFields: [:]
            )
            let token = try await flow.exchange(code: flow.code(from: callback))
            try await session.signedIn(server: base, token: token)
        } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
            // The person closed the sheet; nothing to say.
        } catch {
            errorText = error.localizedDescription
        }
    }

    /// "ledger.example.com" → https://ledger.example.com. Plain http is kept
    /// only when typed, for a server on the home network.
    static func normalize(_ raw: String) -> URL? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        if !s.contains("://") { s = "https://" + s }
        guard let url = URL(string: s), let scheme = url.scheme, ["http", "https"].contains(scheme),
              url.host() != nil
        else { return nil }
        return url
    }

    static func checkReachable(_ base: URL) async throws {
        do {
            let (_, response) = try await Net.session.data(from: base.appending(path: "healthz"))
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                throw APIError.rejected("That server didn't answer like Ledger does.")
            }
        } catch let e as APIError {
            throw e
        } catch {
            throw APIError.rejected("Couldn't reach \(base.host() ?? "that server"). Check the address.")
        }
    }
}

/// Harmony on the closed account book, with the coins and the pencil. She
/// blinks, and picks up a coin while she's letting you in.
private struct SignInScene: View {
    let busy: Bool
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var blink = false

    var body: some View {
        Image(busy ? "desk-signin-found" : blink ? "desk-signin-blink" : "desk-signin")
            .resizable()
            .scaledToFit()
            .accessibilityHidden(true)
            .task {
                while !still, !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(Double.random(in: 2.5...6)))
                    blink = true
                    try? await Task.sleep(for: .milliseconds(130))
                    blink = false
                }
            }
    }
}
