import CryptoKit
import Foundation
import Network
import Observation

/// The last good answer to every read, kept on the phone so the app still
/// shows your ledger on a plane or when the home server is down.
///
/// Files are encrypted by iOS whenever the phone is locked (complete file
/// protection), excluded from backups, and wiped on sign-out. Only reads are
/// cached: a write always goes to the server or fails saying so.
nonisolated enum OfflineStore {
    private static var dir: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return base.appending(path: "offline", directoryHint: .isDirectory)
    }

    private static func file(_ key: String) -> URL {
        let digest = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return dir.appending(path: digest)
    }

    /// A request's identity: server, path and its query, sorted.
    static func key(base: URL, path: String, query: [URLQueryItem]) -> String {
        let q = query.sorted { $0.name < $1.name }.map { "\($0.name)=\($0.value ?? "")" }.joined(separator: "&")
        return "\(base.absoluteString)|\(path)?\(q)"
    }

    static func save(_ data: Data, key: String) {
        do {
            var d = dir
            try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? d.setResourceValues(values)
            try data.write(to: file(key), options: [.atomic, .completeFileProtection])
        } catch {
            // A cache that can't be written is a cache that's empty; reads still work.
        }
    }

    static func load(key: String) -> (data: Data, savedAt: Date)? {
        let url = file(key)
        guard let data = try? Data(contentsOf: url) else { return nil }
        let at = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
        return (data, at)
    }

    static func clear() {
        try? FileManager.default.removeItem(at: dir)
    }
}

/// Whether what's on screen came from the server just now or from the store.
@Observable
final class Connectivity {
    static let shared = Connectivity()

    /// When the oldest thing on screen was saved, while offline; nil when live.
    private(set) var offlineSince: Date?
    /// Bumps when the network comes back after being offline: screens reload.
    private(set) var reconnects = 0

    private let monitor = NWPathMonitor()

    private init() {
        monitor.pathUpdateHandler = { path in
            guard path.status == .satisfied else { return }
            Task { @MainActor in
                let c = Connectivity.shared
                if c.offlineSince != nil { c.reconnects += 1 }
            }
        }
        monitor.start(queue: DispatchQueue(label: "sh.pvi.ledger.path"))
    }

    func servedLive() {
        if offlineSince != nil { offlineSince = nil }
    }

    func servedFromStore(savedAt: Date) {
        offlineSince = min(offlineSince ?? savedAt, savedAt)
    }

    /// Pull to refresh while offline: try again now, whatever the radio says.
    func retry() { reconnects += 1 }
}
