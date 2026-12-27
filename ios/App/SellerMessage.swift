import UIKit
import WebKit

/// First message to a Facebook Marketplace seller. No link can open that message box, so this screen loads the listing,
/// opens "Message seller" and puts the draft in the box. It never presses Send: Keith does.
@MainActor final class SellerMessage: UIViewController, WKNavigationDelegate, WKUIDelegate {
    static let scheme = "myapps-seller"
    /// Tells the Drafts page that this app can open the box. An older app version does not set it.
    static let pageFlag = WKUserScript(source: "window.myAppsSeller = true;", injectionTime: .atDocumentStart, forMainFrameOnly: true)

    private let item: String
    private let text: String
    private let web: WKWebView
    private var returned = false  // after a sign-in Facebook can land on its home page: go back to the listing once

    /// myapps-seller://open?item=<listing id>&text=<draft>
    init?(link: URL) {
        let query = URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems ?? []
        guard let item = query.first(where: { $0.name == "item" })?.value, !item.isEmpty,
              item.allSatisfy({ $0.isASCII && $0.isNumber }),
              let text = query.first(where: { $0.name == "text" })?.value, !text.isEmpty else { return nil }
        self.item = item
        self.text = text
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()  // keeps the Facebook sign-in
        web = WKWebView(frame: .zero, configuration: config)
        super.init(nibName: nil, bundle: nil)
        // Facebook's computer page has the message box and fits a phone screen. Its phone page may push the Facebook app.
        web.customUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.6 Safari/605.1.15"
        web.navigationDelegate = self
        web.uiDelegate = self
        title = "Message seller"
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in
            self?.dismiss(animated: true)
        })
    }

    required init?(coder: NSCoder) { nil }

    static func present(_ link: URL, from web: WKWebView) {
        guard let screen = SellerMessage(link: link), var top = web.window?.rootViewController else { return }
        while let next = top.presentedViewController { top = next }
        top.present(UINavigationController(rootViewController: screen), animated: true)
    }

    private var listing: URL { URL(string: "https://www.facebook.com/marketplace/item/\(item)/")! }

    override func loadView() { view = web }

    override func viewDidLoad() {
        super.viewDidLoad()
        UIPasteboard.general.string = text  // backup: Keith can paste if the box stays empty
        Task {
            if await signedIn() {
                web.load(URLRequest(url: listing))
            } else {
                var login = URLComponents(string: "https://www.facebook.com/login/")!
                login.queryItems = [URLQueryItem(name: "next", value: listing.absoluteString)]
                web.load(URLRequest(url: login.url!))
            }
        }
    }

    private func signedIn() async -> Bool {
        await web.configuration.websiteDataStore.httpCookieStore.allCookies()
            .contains { $0.name == "c_user" && $0.domain.hasSuffix("facebook.com") }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task {
            guard await signedIn() else { return }
            let path = web.url?.path ?? ""
            if path.hasPrefix("/marketplace/item/\(item)") {
                _ = try? await web.callAsyncJavaScript(Self.fill, arguments: ["draft": text], contentWorld: .page)
            } else if !returned, path == "/" || path == "/home.php" {
                returned = true
                web.load(URLRequest(url: listing))
            }
        }
    }

    /// Stay on web pages: Facebook's own fb:// links would leave this screen.
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let scheme = action.request.url?.scheme?.lowercased() else { return .cancel }
        return ["https", "about", "blob", "data"].contains(scheme) ? .allow : .cancel
    }

    /// Opens the box and fills it once. It never touches a text Keith has changed, and never presses Send.
    static let fill = """
    if (window.sellerFill) return 'running';
    window.sellerFill = true;
    const wait = ms => new Promise(r => setTimeout(r, ms));
    const box = () => document.querySelector('[role=dialog] textarea');
    for (let i = 0; i < 60; i++) {
      const t = box();
      if (t) {
        await wait(400);
        const set = Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype, 'value').set;
        set.call(t, draft);
        t.dispatchEvent(new Event('input', {bubbles: true}));
        await wait(600);
        return box() && box().value === draft ? 'filled' : 'not kept';
      }
      if (i % 5 === 0) {
        const b = [...document.querySelectorAll('[role=button][aria-label="Message seller"]')].find(x => x.offsetParent);
        if (b) b.click();
      }
      await wait(400);
    }
    return 'no box';
    """
}
