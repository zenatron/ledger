import SwiftUI

@main
struct LedgerApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var session = Session()
    @AppStorage(AppTheme.key) private var theme = AppTheme.system.rawValue

    init() {
        Typeface.configureNavigationBars()
        Net.dropOldCache()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(session)
                .environment(\.ledgerAccent, session.accent)
                .tint(session.accent)
                .preferredColorScheme(AppTheme(rawValue: theme)?.scheme)
                .task { await session.restore() }
                .task(id: session.me?.member.id) {
                    // Once signed in: ask about notifications, then register this phone.
                    guard session.me != nil else { return }
                    await Push.shared.requestAuthorization()
                }
        }
    }
}

struct RootView: View {
    @Environment(Session.self) private var session

    var body: some View {
        switch session.phase {
        case .restoring:
            Palette.paper.ignoresSafeArea()
        case .signedOut:
            SignInView()
                .transition(.opacity)
        case .unreachable:
            Unreachable()
        case .ready(let me):
            MainTabs(me: me)
                .transition(.opacity)
        }
    }
}

struct MainTabs: View {
    let me: Me
    @Environment(Session.self) private var session
    @Environment(\.ledgerAccent) private var accent
    @State private var tab = MainTabs.initialTab
    @State private var composing: Compose?

    /// A new purchase, perhaps from something already said to Harmony.
    private struct Compose: Identifiable {
        let id = UUID()
        var describe: String?
    }

    /// Not a place: choosing it opens the new purchase form over whichever tab is showing.
    private static let newPurchase = 4

    /// iOS 27 has a role for this; before it, only search was set apart.
    private static var apart: TabRole {
        if #available(iOS 27.0, *) { .prominent } else { .search }
    }

    /// Debug builds take `-LedgerTab N` at launch, so a screen can be checked
    /// in the simulator without tapping to it.
    private static var initialTab: Int {
        #if DEBUG
        UserDefaults.standard.integer(forKey: "LedgerTab")
        #else
        0
        #endif
    }

    var body: some View {
        TabView(selection: Binding(get: { tab }, set: { t in
            if t == Self.newPurchase { composing = Compose() } else { tab = t }
        })) {
            Tab("Ledger", systemImage: "list.bullet.rectangle", value: 0) {
                LedgerScreen(me: me)
            }
            .badge(Push.shared.awaiting)
            Tab("Activity", systemImage: "chart.bar", value: 1) {
                ActivityScreen(me: me)
            }
            Tab("Plan", systemImage: "repeat", value: 2) {
                PlanScreen(me: me)
            }
            Tab("Income", systemImage: "dollarsign.circle", value: 3) {
                IncomeScreen(me: me)
            }
            // The system stands this role apart, at the bar's right end.
            Tab(value: Self.newPurchase, role: Self.apart) {
                Palette.paper.ignoresSafeArea()
            } label: {
                Label { Text("New purchase") } icon: { Image(uiImage: PlusDisc.image(accent)) }
            }
        }
        .sheet(item: $composing) { c in
            NewPurchaseSheet(me: me, describe: c.describe) { _ in Push.shared.dataChanged() }
        }
        .onChange(of: Push.shared.pendingCompose, initial: true) { _, go in
            guard go else { return }
            Push.shared.pendingCompose = false
            composing = Compose()
        }
        .overlay(alignment: .bottom) {
            if let since = Connectivity.shared.offlineSince {
                OfflinePill(since: since)
                    .padding(.bottom, 96)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.snappy(duration: 0.3), value: Connectivity.shared.offlineSince)
        .onChange(of: Connectivity.shared.reconnects) {
            Task { await session.refreshMe() }
        }
        .sheet(isPresented: Binding(get: { AppRoutes.shared.harmonyOpen }, set: { AppRoutes.shared.harmonyOpen = $0 }), onDismiss: {
            // The form she hands over to opens once her own sheet is out of the way.
            guard let text = AppRoutes.shared.describe else { return }
            AppRoutes.shared.describe = nil
            composing = Compose(describe: text)
        }) {
            HarmonySheet(me: me)
        }
        .onChange(of: AppRoutes.shared.tab) { _, t in
            guard let t else { return }
            tab = t
            AppRoutes.shared.tab = nil
        }
        .sensoryFeedback(.selection, trigger: tab)
        // A tapped notification opens its purchase, which lives on the Ledger tab.
        .onChange(of: Push.shared.pendingPurchaseId) { _, id in
            if id != nil {
                composing = nil
                tab = 0
            }
        }
    }
}

/// The plus on its disc of the household's colour. A tab bar draws its own
/// pictures as one-colour shapes, so this one goes in as finished artwork.
enum PlusDisc {
    static func image(_ accent: Color) -> UIImage {
        let side: CGFloat = 50
        let size = CGSize(width: side, height: side)
        return UIGraphicsImageRenderer(size: size).image { _ in
            // The deeper, light-mode shade in both: a white plus reads better on it.
            UIColor(accent).resolvedColor(with: UITraitCollection(userInterfaceStyle: .light)).setFill()
            UIBezierPath(ovalIn: CGRect(origin: .zero, size: size)).fill()
            let plus = UIImage(systemName: "plus", withConfiguration: UIImage.SymbolConfiguration(pointSize: 22, weight: .semibold))?
                .withTintColor(.white, renderingMode: .alwaysOriginal)
            if let plus {
                plus.draw(at: CGPoint(x: (side - plus.size.width) / 2, y: (side - plus.size.height) / 2))
            }
        }
        .withRenderingMode(.alwaysOriginal)
    }
}

struct Unreachable: View {
    @Environment(Session.self) private var session
    @State private var retrying = false

    var body: some View {
        VStack(spacing: 14) {
            HarmonyBird(mood: .asleep).frame(height: 170)
            Text("Can't reach your server")
                .font(Typeface.display(24))
                .foregroundStyle(Palette.ink)
            Text(session.lastServer)
                .font(Typeface.body(15))
                .foregroundStyle(Palette.ink3)
            Button(retrying ? "Trying…" : "Try again") {
                Task {
                    retrying = true
                    await session.restore()
                    retrying = false
                }
            }
            .buttonStyle(InkButtonStyle())
            .frame(maxWidth: 220)
            .disabled(retrying)
            .padding(.top, 8)
            Button("Sign out") { Task { await session.signOut() } }
                .font(Typeface.body(16))
                .foregroundStyle(Palette.ink3)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .paperBackground()
    }
}

/// Said above the tab bar while the screens are showing stored answers.
struct OfflinePill: View {
    let since: Date

    var body: some View {
        Button { Connectivity.shared.retry() } label: {
            HStack(spacing: 8) {
                Image(systemName: "icloud.slash")
                Text("Offline · as of \(since.formatted(.relative(presentation: .named)))")
                    .monospacedDigit()
            }
            .font(Typeface.body(14, .medium))
            .foregroundStyle(Palette.ink2)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .buttonStyle(.glass)
        .accessibilityHint("Tries the server again")
    }
}
