import SwiftUI

@main
struct LedgerApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var session = Session()

    init() {
        Typeface.configureNavigationBars()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(session)
                .environment(\.ledgerAccent, session.accent)
                .tint(session.accent)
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
    @State private var tab = 0

    var body: some View {
        TabView(selection: $tab) {
            Tab("Ledger", systemImage: "list.bullet.rectangle", value: 0) {
                LedgerScreen(me: me)
            }
            .badge(Push.shared.awaiting)
            Tab("Activity", systemImage: "chart.bar", value: 1) {
                ActivityScreen(me: me)
            }
            Tab("Plan", systemImage: "arrow.triangle.2.circlepath", value: 2) {
                ComingSoon(title: "Plan", symbol: "arrow.triangle.2.circlepath",
                           text: "Buckets, recurring bills and the calendar of what's coming.")
            }
            Tab("Income", systemImage: "dollarsign.circle", value: 3) {
                ComingSoon(title: "Income", symbol: "dollarsign.circle",
                           text: "One-off and repeating income, and what's already arrived.")
            }
        }
        .sensoryFeedback(.selection, trigger: tab)
        // A tapped notification opens its purchase, which lives on the Ledger tab.
        .onChange(of: Push.shared.pendingPurchaseId) { _, id in if id != nil { tab = 0 } }
    }
}

struct Unreachable: View {
    @Environment(Session.self) private var session
    @State private var retrying = false

    var body: some View {
        VStack(spacing: 14) {
            CategoryTile(emoji: nil, symbol: "wifi.slash", size: 64)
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
