import Foundation
import Observation
import SwiftUI
import WidgetKit

/// Who is signed in, to which server. The token is in the Keychain; the server
/// address in UserDefaults. Everything else is fetched.
@Observable
final class Session {
    enum Phase: Equatable {
        case restoring
        case signedOut
        /// Signed in, but the server can't be reached right now.
        case unreachable
        case ready(Me)
    }

    private(set) var phase: Phase = .restoring
    private(set) var api: APIClient?
    /// Signed out while the server couldn't be reached, so its copy of the token
    /// still works until someone revokes it there.
    private(set) var tokenLeftBehind = false
    var lastServer: String = UserDefaults.standard.string(forKey: Keys.server) ?? ""

    private enum Keys {
        static let server = "server"
        static let token = "api"
    }

    /// An API client from what's stored, for work outside any view — a
    /// notification action runs before (or without) the UI.
    static func storedClient() -> APIClient? {
        guard let raw = UserDefaults.standard.string(forKey: Keys.server), let server = URL(string: raw),
              let token = Keychain.read(account: Keys.token)
        else { return nil }
        return APIClient(baseURL: server, token: token)
    }

    var me: Me? {
        if case .ready(let me) = phase { return me }
        return nil
    }

    var accent: Color {
        me.map { Palette.accent(hex: $0.workspace.accent) } ?? Palette.accent(hex: "#C9700A")
    }

    func restore() async {
        guard let server = URL(string: lastServer), !lastServer.isEmpty,
              let token = Keychain.read(account: Keys.token)
        else {
            phase = .signedOut
            return
        }
        let api = APIClient(baseURL: server, token: token)
        self.api = api
        // Re-save once so a token from before the widget moves into the shared
        // access group, and tell the widget where the server is.
        Keychain.save(token, account: Keys.token)
        WidgetBridge.server = lastServer
        WidgetBridge.hidden = UserDefaults.standard.bool(forKey: Biometrics.settingKey)
        do {
            phase = .ready(try await api.get("me"))
        } catch APIError.unauthorized {
            forget()
        } catch {
            // Offline with nothing stored yet: stay signed in and offer a retry.
            // (With a stored "me", the read above already succeeded offline.)
            phase = .unreachable
        }
    }

    func signedIn(server: URL, token: String) async throws {
        let api = APIClient(baseURL: server, token: token)
        let me: Me = try await api.get("me")
        Keychain.save(token, account: Keys.token)
        lastServer = server.absoluteString
        UserDefaults.standard.set(lastServer, forKey: Keys.server)
        WidgetBridge.server = lastServer
        self.api = api
        tokenLeftBehind = false
        withAnimation(.easeOut(duration: 0.24)) { phase = .ready(me) }
        await Push.shared.syncWithServer()
    }

    func refreshMe() async {
        guard let api else { return }
        if let me: Me = try? await api.get("me") { phase = .ready(me) }
    }

    /// Revoke this device's token on the server, then forget it here.
    func signOut() async {
        let revoked = await api?.signOut() ?? true
        forget()
        tokenLeftBehind = !revoked
    }

    /// Called when the server says the token no longer works.
    func handle(_ error: Error) {
        if case APIError.unauthorized = error { forget() }
    }

    private func forget() {
        Push.shared.signedOut()
        Keychain.delete(account: Keys.token)
        OfflineStore.clear()
        WidgetBridge.clear()
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetBridge.kind)
        api = nil
        withAnimation(.easeOut(duration: 0.24)) { phase = .signedOut }
    }
}
