import SwiftUI
import UIKit

/// One web app on the My Apps main page. Add a line to `all` to add an app (and a tile image to the asset catalogue).
struct HubApp: Identifiable, Hashable {
    let id: String
    let name: String
    let url: URL
    let tile: String
    let offline: String
    /// Keep a copy of the page on the phone and show it when there is no signal. Only for a page that runs without a sign-in check.
    var keepsCopy = false

    static let all: [HubApp] = [
        HubApp(id: "workouts", name: "Workouts", url: URL(string: "https://kijtilhijrow.github.io/workout-log/")!,
               tile: "tile-workouts", offline: "Can't load Workouts: check your connection"),
        HubApp(id: "doses", name: "Doses", url: URL(string: "https://kijtilhijrow.github.io/workout-log/doses/")!,
               tile: "tile-doses", offline: "Can't load Doses: check your connection"),
        HubApp(id: "questions", name: "Questions", url: URL(string: "https://kijtilhijrow.github.io/workout-log/questions/")!,
               tile: "tile-questions", offline: "Can't load Questions: check your connection", keepsCopy: true),
        HubApp(id: "budget", name: "Budget", url: URL(string: "https://kijtilhijrow.github.io/workout-log/budget/")!,
               tile: "tile-budget", offline: "Can't load Budget: check your connection"),
        HubApp(id: "drafts", name: "Drafts", url: URL(string: "https://keith-o.tailcb4827.ts.net/")!,
               tile: "tile-drafts", offline: "Hub not reachable: turn on Tailscale"),
        HubApp(id: "sell", name: "Sell My Stuff", url: URL(string: "https://kijtilhijrow.github.io/sell-my-stuff/")!,
               tile: "tile-sell", offline: "Can't load Sell My Stuff: check your connection"),
        HubApp(id: "shortcuts", name: "Shortcuts", url: URL(string: "https://keith-o.tailcb4827.ts.net/shortcuts/")!,
               tile: "tile-shortcuts", offline: "PC not reachable: turn on Tailscale"),
    ]
}

/// Which app is on screen. Each app's web view stays alive after its first open, so it keeps its place.
@MainActor final class Router: ObservableObject {
    static let shared = Router()
    @Published var current: HubApp?
    @Published private(set) var models: [String: WebAppModel] = [:]

    func open(_ app: HubApp) {
        if models[app.id] == nil { models[app.id] = WebAppModel(app: app) }
        current = app
    }

    /// Home Screen long-press menu (UIApplicationShortcutItems in project.yml). The type is the app id.
    func open(shortcut type: String) {
        if let app = HubApp.all.first(where: { $0.id == type }) { open(app) }
    }

    /// A Home Screen icon of one app (home-icons.py): myapps://<app id>. Returns false for any other link.
    func open(link: URL) -> Bool {
        guard link.scheme == "myapps", let app = HubApp.all.first(where: { $0.id == link.host }) else { return false }
        open(app)
        return true
    }
}

@main
struct MyAppsApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var router = Router.shared

    var body: some Scene {
        WindowGroup { RootView().environmentObject(router) }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        DoseReminders.shared.start()
        return true
    }

    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        if let item = options.shortcutItem {  // cold start from the long-press menu
            let type = item.type
            Task { @MainActor in Router.shared.open(shortcut: type) }
        }
        let config = UISceneConfiguration(name: nil, sessionRole: session.role)
        config.delegateClass = SceneDelegate.self
        return config
    }
}

final class SceneDelegate: NSObject, UIWindowSceneDelegate {
    func windowScene(_ windowScene: UIWindowScene, performActionFor shortcutItem: UIApplicationShortcutItem,
                     completionHandler: @escaping (Bool) -> Void) {
        let type = shortcutItem.type
        Task { @MainActor in Router.shared.open(shortcut: type) }
        completionHandler(true)
    }
}

struct RootView: View {
    @EnvironmentObject private var router: Router
    @ObservedObject private var share = LiveShare.shared

    var body: some View {
        ZStack {
            HomeView()
            ForEach(HubApp.all) { app in
                if let model = router.models[app.id] {
                    let shown = router.current == app
                    WebAppScreen(model: model)
                        .opacity(shown ? 1 : 0)
                        .allowsHitTesting(shown)
                        .accessibilityHidden(!shown)
                }
            }
        }
        .gesture(LeftEdgeSwipe { router.current = nil })
        .safeAreaInset(edge: .bottom) { LiveShareBar() }
        .onOpenURL { if !DoseReminders.shared.open($0), !router.open(link: $0) { share.open($0) } }
        .alert("Live location", isPresented: Binding(get: { share.problem != nil }, set: { if !$0 { share.problem = nil } })) {
            Button("OK") {}
        } message: { Text(share.problem ?? "") }
    }
}

/// The way back to the main page: a swipe from the left edge, over any web page (Keith wanted no Home button, 30 Dec 2026).
struct LeftEdgeSwipe: UIGestureRecognizerRepresentable {
    let action: () -> Void

    /// The page's own scroll view must not block the swipe.
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizer(_ gesture: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIScreenEdgePanGestureRecognizer {
        let swipe = UIScreenEdgePanGestureRecognizer()
        swipe.edges = .left
        swipe.delegate = context.coordinator
        return swipe
    }

    func handleUIGestureRecognizerAction(_ swipe: UIScreenEdgePanGestureRecognizer, context: Context) {
        if swipe.state == .ended, swipe.translation(in: swipe.view).x > 60 { action() }
    }
}

struct HomeView: View {
    @EnvironmentObject private var router: Router
    private let columns = [GridItem(.flexible(), spacing: 18), GridItem(.flexible(), spacing: 18)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("My Apps").font(.largeTitle.bold()).padding(.top, 12)
                LazyVGrid(columns: columns, spacing: 22) {
                    ForEach(HubApp.all) { app in
                        Button { router.open(app) } label: {
                            VStack(spacing: 8) {
                                Image(app.tile)
                                    .resizable()
                                    .scaledToFit()
                                    .frame(width: 100, height: 100)
                                    .clipShape(RoundedRectangle(cornerRadius: 23, style: .continuous))
                                Text(app.name).font(.footnote).foregroundStyle(.primary)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 26)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemBackground))
    }
}
