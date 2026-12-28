import Foundation

enum APIError: LocalizedError {
    case unauthorized
    case rejected(String)
    /// A form the server turned down, with whatever it sent back (a statement's
    /// headers for the column mapper, say).
    case form(String, Data)
    case notFound
    case server(Int)
    case transport(Error)
    case decoding(Error)

    var errorDescription: String? {
        switch self {
        case .unauthorized: "You've been signed out. Sign in again to continue."
        case .rejected(let message): message
        case .form(let message, _): message
        case .notFound: "That's no longer here."
        case .server(let status): "The server had a problem (\(status))."
        case .transport: "Couldn't reach your Ledger server."
        case .decoding: "The server sent something this version of the app doesn't understand."
        }
    }
}

/// Talks to one Ledger server's /api/v1 as one member, with their bearer token.
struct APIClient: Sendable {
    let baseURL: URL
    let token: String

    nonisolated static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .custom { decoder in
            let s = try decoder.singleValueContainer().decode(String.self)
            if let date = try? Date(s, strategy: .iso8601.year().month().day().time(includingFractionalSeconds: true)) {
                return date
            }
            if let date = try? Date(s, strategy: .iso8601) { return date }
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Bad date \(s)"))
        }
        return d
    }()

    /// A read. A good answer is kept in the offline store; when the server
    /// can't be reached, the last good answer is served instead and the app
    /// says it's offline.
    func get<T: Decodable & Sendable>(_ path: String, query: [URLQueryItem] = []) async throws -> T {
        let key = OfflineStore.key(base: baseURL, path: path, query: query)
        do {
            let data = try await raw(path, method: "GET", query: query)
            let value: T = try decode(data)
            OfflineStore.save(data, key: key)
            Connectivity.shared.servedLive()
            return value
        } catch APIError.transport(let underlying) {
            guard let cached = OfflineStore.load(key: key), let value: T = try? decode(cached.data) else {
                throw APIError.transport(underlying)
            }
            Connectivity.shared.servedFromStore(savedAt: cached.savedAt)
            return value
        }
    }

    func post<T: Decodable & Sendable>(_ path: String, body: [String: String]? = nil) async throws -> T {
        try decode(await raw(path, method: "POST", json: body.map { try JSONEncoder().encode($0) }))
    }

    /// `timeout` is for the one call that may sit on a slow answer (Harmony).
    func post<T: Decodable & Sendable, B: Encodable>(_ path: String, json: B, timeout: TimeInterval? = nil) async throws -> T {
        try decode(await raw(path, method: "POST", body: try JSONEncoder().encode(json), contentType: "application/json",
                             timeout: timeout))
    }

    func delete(_ path: String, json: [String: String]? = nil) async throws {
        _ = try await raw(path, method: "DELETE", json: json.map { try JSONEncoder().encode($0) })
    }

    /// Raw bytes up (a photo), JSON back.
    func put(_ path: String, data: Data, contentType: String) async throws {
        _ = try await raw(path, method: "PUT", body: data, contentType: contentType)
    }

    /// Raw bytes (a photo), kept offline like every read.
    func data(_ path: String) async throws -> Data {
        let key = OfflineStore.key(base: baseURL, path: path, query: [])
        do {
            let data = try await raw(path, method: "GET")
            OfflineStore.save(data, key: key)
            return data
        } catch APIError.transport(let underlying) {
            guard let cached = OfflineStore.load(key: key) else { throw APIError.transport(underlying) }
            return cached.data
        }
    }

    /// Files up as multipart/form-data (scanned statement pages), JSON back.
    func multipart<T: Decodable & Sendable>(_ path: String, files: [(field: String, name: String, type: String, data: Data)],
                                            query: [URLQueryItem] = []) async throws -> T {
        let boundary = "ledger-\(UUID().uuidString)"
        var body = Data()
        for f in files {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(f.field)\"; filename=\"\(f.name)\"\r\nContent-Type: \(f.type)\r\n\r\n".utf8))
            body.append(f.data)
            body.append(Data("\r\n".utf8))
        }
        body.append(Data("--\(boundary)--\r\n".utf8))
        return try decode(await raw(path, method: "POST", query: query, body: body,
                                    contentType: "multipart/form-data; boundary=\(boundary)"))
    }

    /// Whether the server let go of the token: it said so, or already had.
    func signOut() async -> Bool {
        do {
            _ = try await raw("auth/token", method: "DELETE")
            return true
        } catch APIError.unauthorized {
            return true
        } catch {
            return false
        }
    }

    private func decode<T: Decodable>(_ data: Data) throws -> T {
        do {
            return try Self.decoder.decode(T.self, from: data)
        } catch {
            throw APIError.decoding(error)
        }
    }

    private func raw(
        _ path: String, method: String, query: [URLQueryItem] = [], json: Data? = nil
    ) async throws -> Data {
        try await raw(path, method: method, query: query, body: json, contentType: json == nil ? nil : "application/json")
    }

    private func raw(
        _ path: String, method: String, query: [URLQueryItem] = [], body: Data?, contentType: String?,
        timeout: TimeInterval? = nil
    ) async throws -> Data {
        var url = baseURL.appending(path: "api/v1/\(path)")
        if !query.isEmpty { url.append(queryItems: query) }
        var req = URLRequest(url: url)
        req.httpMethod = method
        if let timeout { req.timeoutInterval = timeout }
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            req.setValue(contentType, forHTTPHeaderField: "Content-Type")
            req.httpBody = body
        }
        #if DEBUG
        // `-LedgerOffline YES` at launch: every request fails as if the radio were off.
        if UserDefaults.standard.bool(forKey: "LedgerOffline") { throw APIError.transport(URLError(.notConnectedToInternet)) }
        #endif
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await Net.session.data(for: req)
        } catch {
            throw APIError.transport(error)
        }
        guard let http = response as? HTTPURLResponse else { throw APIError.server(0) }
        switch http.statusCode {
        case 200..<300: return data
        case 401: throw APIError.unauthorized
        case 404: throw APIError.notFound
        case 422:
            throw APIError.form(Self.message(in: data) ?? "That didn't work.", data)
        case 400..<500:
            throw APIError.rejected(Self.message(in: data) ?? "That didn't work.")
        default: throw APIError.server(http.statusCode)
        }
    }

    nonisolated static func message(in data: Data) -> String? {
        struct Envelope: Decodable { struct E: Decodable { let message: String }; let error: E }
        return (try? JSONDecoder().decode(Envelope.self, from: data))?.error.message
    }
}
