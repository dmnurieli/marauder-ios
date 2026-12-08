import SwiftUI

@main
struct MarauderMobileApp: App {
    @State private var engine = MarauderEngine()
    @State private var router = Router.fromEnvironment()
    @State private var appearance = Appearance()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(engine)
                .environment(router)
                .environment(appearance)
                .preferredColorScheme(.dark)
                .tint(Theme.signal)
        }
    }
}

/// Navigation state that any screen may request (e.g. "Change target" jumps to
/// Recon). Kept out of the engine so the engine stays testable and UI-agnostic.
@MainActor
@Observable
final class Router {
    var tab: InstrumentTab

    init(tab: InstrumentTab = .recon) {
        self.tab = tab
    }

    /// Test/review hook, matching the desktop app's `MARAUDER_TAB` env var.
    static func fromEnvironment() -> Router {
        let env = ProcessInfo.processInfo.environment
        #if DEBUG
        if let raw = env["MARAUDER_TAB"] ?? env["SIMCTL_CHILD_MARAUDER_TAB"],
           let tab = InstrumentTab(rawValue: raw) {
            return Router(tab: tab)
        }
        #endif
        return Router()
    }
}
