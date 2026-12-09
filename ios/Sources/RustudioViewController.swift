import UIKit
import WebKit

final class RustudioViewController: UIViewController, WKNavigationDelegate, WKUIDelegate {
    // WebGL2 is the reliable renderer inside WKWebView. The site reads
    // ?webgl=1 and skips the WebGPU path.
    private static let homeURL = URL(string: "https://web.rustudio.org/?webgl=1")!

    private let background = UIColor(red: 25.0 / 255.0,
                                     green: 26.0 / 255.0,
                                     blue: 31.0 / 255.0,
                                     alpha: 1.0)

    private var webView: WKWebView!
    private var retries = 0

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = background

        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = true
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.backgroundColor = background
        webView.isOpaque = false
        webView.allowsBackForwardNavigationGestures = false
        webView.allowsLinkPreview = false
        if #available(iOS 15.0, *) {
            webView.underPageBackgroundColor = background
        }
        if #available(iOS 16.4, *) {
            webView.isInspectable = true
        }

        let scrollView = webView.scrollView
        scrollView.backgroundColor = background
        scrollView.bounces = false
        scrollView.isScrollEnabled = false
        scrollView.delaysContentTouches = false
        scrollView.contentInsetAdjustmentBehavior = .never

        webView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(webView)
        NSLayoutConstraint.activate([
            webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            webView.topAnchor.constraint(equalTo: view.topAnchor),
            webView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])

        self.webView = webView
        webView.load(URLRequest(url: Self.homeURL))
    }

    override var prefersStatusBarHidden: Bool { true }

    override var prefersHomeIndicatorAutoHidden: Bool { true }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        retries = 0
    }

    func webView(
        _ webView: WKWebView,
        didFailProvisionalNavigation navigation: WKNavigation!,
        withError error: Error
    ) {
        retrySoon()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        retrySoon()
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        webView.reload()
    }

    private func retrySoon() {
        guard retries < 3 else { return }
        retries += 1
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
            guard let self else { return }
            self.webView.load(URLRequest(url: Self.homeURL))
        }
    }

    // target="_blank" links and window.open() open in the same full-screen view.
    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if navigationAction.targetFrame == nil {
            webView.load(navigationAction.request)
        }
        return nil
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.allow)
            return
        }
        let scheme = url.scheme?.lowercased() ?? ""
        if scheme == "http" || scheme == "https" || scheme == "about"
            || scheme == "data" || scheme == "blob" {
            decisionHandler(.allow)
        } else {
            UIApplication.shared.open(url, options: [:], completionHandler: nil)
            decisionHandler(.cancel)
        }
    }
}
