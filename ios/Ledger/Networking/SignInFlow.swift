import AuthenticationServices
import CryptoKit
import Foundation
import UIKit

/// Signing in hands off to the server's own sign-in page (/auth/app) in the
/// system browser sheet, so Pocket ID and passkeys work exactly as on the web.
/// The page redirects back to ledger://auth with a one-time code, which is
/// traded — with the PKCE verifier only this app holds — for an API token.
struct SignInFlow {
    static let callbackScheme = "ledger"

    let server: URL
    let verifier: String
    let state: String

    init(server: URL) {
        self.server = server
        verifier = Self.randomURLSafe(bytes: 32)
        state = Self.randomURLSafe(bytes: 24)
    }

    var authorizeURL: URL {
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64URLEncoded
        var url = server.appending(path: "auth/app")
        url.append(queryItems: [
            .init(name: "code_challenge", value: challenge),
            .init(name: "code_challenge_method", value: "S256"),
            .init(name: "redirect_uri", value: "ledger://auth"),
            .init(name: "state", value: state),
            .init(name: "device", value: UIDevice.current.name),
        ])
        return url
    }

    /// Pull the code out of the callback, refusing one that isn't ours.
    func code(from callback: URL) throws -> String {
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let value = { (name: String) in items.first { $0.name == name }?.value }
        guard value("state") == state, let code = value("code") else {
            throw APIError.rejected("Sign-in was interrupted. Try again.")
        }
        return code
    }

    func exchange(code: String) async throws -> String {
        var req = URLRequest(url: server.appending(path: "api/v1/auth/token"))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONEncoder().encode(["code": code, "code_verifier": verifier])
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await Net.session.data(for: req)
        } catch {
            throw APIError.transport(error)
        }
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw APIError.rejected(APIClient.message(in: data) ?? "Sign-in failed. Try again.")
        }
        struct TokenResponse: Decodable { let token: String }
        return try JSONDecoder().decode(TokenResponse.self, from: data).token
    }

    private static func randomURLSafe(bytes: Int) -> String {
        var buf = [UInt8](repeating: 0, count: bytes)
        // Without real randomness the code exchange protects nothing, so don't start one.
        precondition(SecRandomCopyBytes(kSecRandomDefault, bytes, &buf) == errSecSuccess)
        return Data(buf).base64URLEncoded
    }
}

extension Data {
    var base64URLEncoded: String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
