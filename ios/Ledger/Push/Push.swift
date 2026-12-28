import Observation
import SwiftUI
import UIKit
import UserNotifications

/// Push for Ledger: registering this phone with the server, the Approve/Deny
/// buttons on an approval request, and opening the right purchase on a tap.
///
/// Approve and Deny run without opening the app but require the phone to be
/// unlocked first (`.authenticationRequired`): approving money from a locked
/// screen someone else is holding is exactly what shouldn't be possible.
@Observable
final class Push {
    static let shared = Push()

    static let approvalCategory = "APPROVAL_REQUEST"
    static let approveAction = "APPROVE"
    static let denyAction = "DENY"

    /// A purchase a notification asked to open; the ledger consumes it.
    var pendingPurchaseId: String?
    /// The home-screen "New purchase" quick action was used.
    var pendingCompose = false
    /// Bumped when a notification arrives in the foreground, so lists refresh.
    private(set) var arrivals = 0

    /// Something changed outside a screen's own flow (Harmony acted): screens
    /// listening for arrivals reload, as they do for a notification.
    func dataChanged() { arrivals += 1 }
    /// Requests waiting on this person: the Ledger tab badge and the app icon's.
    private(set) var awaiting = 0

    func setAwaiting(_ n: Int) {
        guard n != awaiting else { return }
        awaiting = n
        UNUserNotificationCenter.current().setBadgeCount(n)
    }

    private var deviceToken: String?
    private var registeredFor: String?

    static var environment: String {
        #if DEBUG
        "sandbox"
        #else
        "production"
        #endif
    }

    func configureCategories() {
        let approve = UNNotificationAction(
            identifier: Self.approveAction, title: "Approve",
            options: [.authenticationRequired], icon: .init(systemImageName: "checkmark"))
        let deny = UNTextInputNotificationAction(
            identifier: Self.denyAction, title: "Deny…",
            options: [.authenticationRequired, .destructive], icon: .init(systemImageName: "xmark"),
            textInputButtonTitle: "Deny", textInputPlaceholder: "Reason (optional)")
        let category = UNNotificationCategory(
            identifier: Self.approvalCategory, actions: [approve, deny], intentIdentifiers: [],
            options: [.hiddenPreviewsShowTitle])
        UNUserNotificationCenter.current().setNotificationCategories([category])
    }

    /// Ask once after sign-in; iOS remembers the answer.
    func requestAuthorization() async {
        let center = UNUserNotificationCenter.current()
        let granted = (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        if granted { UIApplication.shared.registerForRemoteNotifications() }
    }

    func didRegister(token: Data) {
        deviceToken = token.map { String(format: "%02x", $0) }.joined()
        Task { await syncWithServer() }
    }

    /// Tell the server where to reach this phone, once per sign-in.
    func syncWithServer() async {
        guard let deviceToken, let api = Session.storedClient() else { return }
        let key = "\(api.token.prefix(12))|\(deviceToken)"
        guard registeredFor != key else { return }
        nonisolated struct OK: Decodable, Sendable { let ok: Bool }
        let body = ["deviceToken": deviceToken, "environment": Self.environment]
        if (try? await api.post("devices", body: body) as OK) != nil { registeredFor = key }
    }

    func signedOut() {
        registeredFor = nil
    }

    func noteArrival() { arrivals += 1 }

    /// Approve or deny from the notification, with the token in the Keychain.
    func decide(purchaseId: String, approve: Bool, reason: String?) async {
        guard let api = Session.storedClient() else { return }
        nonisolated struct Result: Decodable, Sendable { let state: String }
        var body: [String: String]? = nil
        if !approve, let reason, !reason.trimmingCharacters(in: .whitespaces).isEmpty {
            body = ["reason": reason]
        }
        do {
            let _: Result = try await api.post("purchases/\(purchaseId)/\(approve ? "approve" : "deny")", body: body)
            await confirm(approve ? "Approved" : "Denied", ok: true)
        } catch {
            // Already decided by someone else, or the request changed: say so
            // rather than failing silently on the lock screen.
            await confirm(error.localizedDescription, ok: false)
        }
        arrivals += 1
    }

    private func confirm(_ text: String, ok: Bool) async {
        let content = UNMutableNotificationContent()
        content.title = ok ? text : "Couldn't do that"
        content.body = ok ? "" : text
        content.sound = nil
        let req = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        try? await UNUserNotificationCenter.current().add(req)
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        Push.shared.configureCategories()
        return true
    }

    func application(
        _ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        // Launched from the quick action: remember it for when the ledger appears.
        if options.shortcutItem?.type == SceneDelegate.newPurchase { Push.shared.pendingCompose = true }
        let config = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        config.delegateClass = SceneDelegate.self
        return config
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        Push.shared.didRegister(token: deviceToken)
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        #if DEBUG
        print("push: registration failed: \(error.localizedDescription)")
        #endif
    }

    // Foreground: show it anyway (it's usually someone else's request), and refresh.
    //
    // Both answer through the completion handler, on the main actor. UIKit takes
    // that call as its cue to photograph the app and aborts if it comes from another
    // thread, which is where Swift finishes the `async` versions of these methods:
    // tapping a notification crashed the app.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping @Sendable (UNNotificationPresentationOptions) -> Void
    ) {
        Task { @MainActor in
            Push.shared.noteArrival()
            completionHandler([.banner, .list, .sound])
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping @Sendable () -> Void
    ) {
        let purchaseId = response.notification.request.content.userInfo["purchaseId"] as? String
        let action = response.actionIdentifier
        let reason = (response as? UNTextInputNotificationResponse)?.userText
        Task { @MainActor in
            defer { completionHandler() }
            guard let purchaseId else { return }
            switch action {
            case Push.approveAction:
                await Push.shared.decide(purchaseId: purchaseId, approve: true, reason: nil)
            case Push.denyAction:
                await Push.shared.decide(purchaseId: purchaseId, approve: false, reason: reason)
            case UNNotificationDefaultActionIdentifier:
                Push.shared.pendingPurchaseId = purchaseId
            default:
                break
            }
        }
    }
}

/// Receives the home-screen quick action while the app is already running, and
/// covers the app as it leaves the screen.
final class SceneDelegate: NSObject, UIWindowSceneDelegate {
    static let newPurchase = "sh.pvi.ledger.new"

    // Not the `async` version, for the reason given at the notification handlers.
    func windowScene(
        _ windowScene: UIWindowScene, performActionFor shortcutItem: UIApplicationShortcutItem,
        completionHandler: @escaping (Bool) -> Void
    ) {
        let ours = shortcutItem.type == Self.newPurchase
        if ours { Push.shared.pendingCompose = true }
        completionHandler(ours)
    }

    /// iOS photographs the app as it goes to the background, keeps the picture on
    /// disk and shows it in the app switcher. It gets blank paper: a window of its
    /// own, because sheets sit above anything drawn in the app's.
    private var cover: UIWindow?

    func sceneDidEnterBackground(_ scene: UIScene) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        window.rootViewController = UIViewController()
        window.rootViewController?.view.backgroundColor = UIColor(Palette.paper)
        window.overrideUserInterfaceStyle = scene.windows.first?.traitCollection.userInterfaceStyle ?? .unspecified
        window.isHidden = false
        window.layoutIfNeeded()
        cover = window
    }

    func sceneWillEnterForeground(_ scene: UIScene) {
        cover?.isHidden = true
        cover = nil
    }
}
