import Foundation

/// The one way this app and its widget reach the network. What comes back is
/// the household's money, so nothing is left behind on disk by the system: no
/// response cache, no cookies. (What should survive offline is kept by
/// OfflineStore, which encrypts it and clears it on sign-out.)
nonisolated enum Net {
    static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.urlCache = nil
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.httpCookieStorage = nil
        c.httpShouldSetCookies = false
        return URLSession(configuration: c, delegate: SameServer(), delegateQueue: nil)
    }()

    /// Versions before this one used the shared session, which kept responses.
    static func dropOldCache() {
        URLCache.shared.removeAllCachedResponses()
    }

    /// Whether a redirect stays with the server the person chose. The bearer
    /// token rides on every request, so it may only follow to the same place,
    /// or from http to https on the same host.
    static func staysPut(from: URL?, to: URL?) -> Bool {
        guard let from, let to, let a = from.host()?.lowercased(), a == to.host()?.lowercased() else { return false }
        if from.scheme == "http", to.scheme == "https" { return true }
        return from.scheme == to.scheme && from.port == to.port
    }
}

private nonisolated final class SameServer: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        // Refused, the 3xx itself is the answer, and callers treat it as an error.
        completionHandler(Net.staysPut(from: response.url, to: request.url) ? request : nil)
    }
}
