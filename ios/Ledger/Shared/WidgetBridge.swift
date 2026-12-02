import Foundation

/// What the app and the Safe to Spend widget share, through the App Group:
/// the server's address, the last figure the app saw (so the widget has
/// something to show before it can fetch, or when it can't), and whether
/// the figure is behind Face ID. The token itself stays in the Keychain, in
/// the shared access group, readable only while the phone is unlocked.
nonisolated enum WidgetBridge {
    static let kind = "SafeToSpend"

    struct Snapshot: Codable, Sendable, Equatable {
        let workspaceName: String
        let accent: String
        let currency: String
        let freeMinor: Int
        /// "clear", "tight" or "over".
        let status: String
        let summary: String
        /// The last day the figure covers, "YYYY-MM-DD".
        let through: String
        let savedAt: Date
    }

    static var groupID: String? {
        Bundle.main.object(forInfoDictionaryKey: "LedgerAppGroup") as? String
    }

    static var defaults: UserDefaults? {
        groupID.flatMap { UserDefaults(suiteName: $0) }
    }

    private enum Keys {
        static let snapshot = "widget.snapshot"
        static let server = "widget.server"
        static let hidden = "widget.hidden"
    }

    static func save(_ snapshot: Snapshot) {
        guard let d = defaults, let data = try? JSONEncoder().encode(snapshot) else { return }
        d.set(data, forKey: Keys.snapshot)
    }

    static func load() -> Snapshot? {
        guard let data = defaults?.data(forKey: Keys.snapshot) else { return nil }
        return try? JSONDecoder().decode(Snapshot.self, from: data)
    }

    static var server: String? {
        get { defaults?.string(forKey: Keys.server) }
        set { defaults?.set(newValue, forKey: Keys.server) }
    }

    /// Mirrors Settings → "Face ID to show Safe to Spend": the widget then
    /// shows the figure masked rather than to anyone holding the phone.
    static var hidden: Bool {
        get { defaults?.bool(forKey: Keys.hidden) ?? false }
        set { defaults?.set(newValue, forKey: Keys.hidden) }
    }

    static func clear() {
        defaults?.removeObject(forKey: Keys.snapshot)
        defaults?.removeObject(forKey: Keys.server)
    }
}
