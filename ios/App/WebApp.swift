import SwiftUI
import UIKit
import WebKit

/// One app's web view. Links to the app's own site stay inside; other sites and app links
/// (wa.me, googlegmail://, tg://, ig.me, target=_blank) open in their own app or Safari.
@MainActor final class WebAppModel: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
    let app: HubApp
    let web: WKWebView
    @Published var failed = false
    private let rest: RestTimer
    private var copyLoad: WKNavigation?  // the load of the kept copy, so it is not saved again and not tried twice
    private var openIn: UIDocumentInteractionController?  // must stay alive while its menu is open

    init(app: HubApp) {
        self.app = app
        let timer = RestTimer()
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        if app.id == "workouts" { config.userContentController.add(timer, name: "rest") }
        if app.id == "doses" { config.userContentController.add(DoseReminders.shared, name: "doses") }
        rest = timer
        web = WKWebView(frame: .zero, configuration: config)
        super.init()
        timer.web = web
        if app.id == "doses" { DoseReminders.shared.web = web }
        if app.id == "workouts" { letTickGoOn() }
        web.navigationDelegate = self
        web.uiDelegate = self
        web.allowsBackForwardNavigationGestures = false
        let refresh = UIRefreshControl()  // pull down from the top to load the app again
        refresh.addTarget(self, action: #selector(pulled), for: .valueChanged)
        web.scrollView.refreshControl = refresh
        NotificationCenter.default.addObserver(self, selector: #selector(becameActive),
                                               name: UIApplication.didBecomeActiveNotification, object: nil)
        load()
    }

    /// Workouts opens the next box after the keyboard's tick. On Keith's iPhone (iOS 27) WebKit opened no keyboard for the
    /// page's own focus() after "Done" (27 Dec 2026). WebKit's input delegate can allow it. That delegate is not in the
    /// public API, so check that it exists first; without it the page works as before.
    private func letTickGoOn() {
        let set = NSSelectorFromString("_setInputDelegate:")
        if web.responds(to: set) { web.perform(set, with: self) }
    }

    /// Only while this app is on screen: the web view stays alive behind the main page.
    @objc(_webView:focusShouldStartInputSession:)
    func focusShouldStart(_ webView: WKWebView, info: AnyObject) -> Bool { Router.shared.current == app }

    func load() {
        failed = false
        web.load(URLRequest(url: app.url))
    }

    /// Back from Settings or Tailscale: try a failed app again by itself.
    @objc private func becameActive() { if failed { load() } }

    /// A fresh load from the app's start page, so a page that never loaded (or loaded half) starts again.
    @objc private func pulled() { load() }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        web.scrollView.refreshControl?.endRefreshing()
        if navigation !== copyLoad { keepCopy() }
    }

    private var copyFile: URL? {
        guard app.keepsCopy else { return nil }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("page-\(app.id).html")
    }

    private func keepCopy() {
        guard let file = copyFile else { return }
        let page = app.url
        Task {
            guard let (data, response) = try? await URLSession.shared.data(from: page),
                  (response as? HTTPURLResponse)?.statusCode == 200 else { return }
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: file, options: .atomic)
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = action.request.url, let scheme = url.scheme?.lowercased() else { return .allow }
        if ["about", "blob", "data", "javascript"].contains(scheme) { return .allow }
        if url.pathExtension.lowercased() == "shortcut" {
            await addShortcut(url)
            return .cancel
        }
        let isWeb = scheme == "http" || scheme == "https"
        let leaves = !isWeb || action.targetFrame == nil
            || (action.navigationType == .linkActivated && url.host != app.url.host)
        if leaves {
            UIApplication.shared.open(url, options: [:], completionHandler: nil)
            return .cancel
        }
        return .allow
    }

    /// Get a signed .shortcut file and offer it to the Shortcuts app. shortcuts://import-shortcut takes iCloud links
    /// only, so the "open in" menu is the shortest way. If the file or the menu fails, Safari downloads the file.
    private func addShortcut(_ url: URL) async {
        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(url.lastPathComponent)
            try data.write(to: file, options: .atomic)
            let menu = UIDocumentInteractionController(url: file)
            openIn = menu
            let anchor = CGRect(x: web.bounds.midX, y: web.bounds.maxY - 1, width: 1, height: 1)
            if menu.presentOpenInMenu(from: anchor, in: web, animated: true) { return }
        } catch {}
        await UIApplication.shared.open(url)
    }

    /// window.open from page script.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url { UIApplication.shared.open(url, options: [:], completionHandler: nil) }
        return nil
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        noteFailure(error, of: navigation)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        noteFailure(error, of: navigation)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { load() }

    private func noteFailure(_ error: Error, of navigation: WKNavigation?) {
        web.scrollView.refreshControl?.endRefreshing()
        let e = error as NSError
        // -999: a newer load replaced this one. 102: a link we sent to another app.
        if e.code == NSURLErrorCancelled || (e.domain == "WebKitErrorDomain" && e.code == 102) { return }
        let wasCopy = navigation != nil && navigation === copyLoad
        if !wasCopy, let file = copyFile, let html = try? String(contentsOf: file, encoding: .utf8) {
            copyLoad = web.loadSimulatedRequest(URLRequest(url: app.url), responseHTML: html)
            return
        }
        failed = true
    }
}

struct WebAppScreen: View {
    @ObservedObject var model: WebAppModel

    var body: some View {
        ZStack {
            WebViewHost(web: model.web).ignoresSafeArea()
            if model.failed {
                VStack(spacing: 14) {
                    Image(model.app.tile)
                        .resizable()
                        .frame(width: 72, height: 72)
                        .clipShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
                    Text(model.app.offline).font(.headline).multilineTextAlignment(.center)
                    Button("Retry") { model.load() }.buttonStyle(.borderedProminent)
                }
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(.systemBackground))
            }
        }
    }
}

struct WebViewHost: UIViewRepresentable {
    let web: WKWebView
    func makeUIView(context: Context) -> WKWebView { web }
    func updateUIView(_ web: WKWebView, context: Context) {}
}
