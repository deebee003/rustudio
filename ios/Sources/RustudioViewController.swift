import UIKit
import UniformTypeIdentifiers
import WebKit

final class RustudioViewController: UIViewController, WKNavigationDelegate, WKUIDelegate,
    UIDocumentPickerDelegate
{
    private final class ScriptBridge: NSObject, WKScriptMessageHandler {
        weak var controller: RustudioViewController?

        func userContentController(
            _ userContentController: WKUserContentController,
            didReceive message: WKScriptMessage
        ) {
            controller?.handleScriptMessage(message)
        }
    }

    private let background = UIColor(red: 25.0 / 255.0,
                                     green: 26.0 / 255.0,
                                     blue: 31.0 / 255.0,
                                     alpha: 1.0)

    private var webView: WKWebView!
    private var server: LocalWebServer?
    private var homeURL: URL?
    private var retries = 0
    private var pageReady = false
    private var pendingOpen: (name: String, data: Data)?
    private var openPicker: UIDocumentPickerViewController?
    private let bridge = ScriptBridge()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = background

        let configuration = WKWebViewConfiguration()
        // Persistent store: the Studio asset cache, accounts and settings stay
        // in the app's data container on the iPad. The fixed server port keeps
        // their page origin the same on every launch.
        configuration.websiteDataStore = WKWebsiteDataStore.default()
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = true
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        // Tells the page it is the iOS app: there is no browser tab or window
        // to open, so Cmd+N / Cmd+W / Cmd+T belong to Studio's shortcuts.
        configuration.userContentController.addUserScript(
            WKUserScript(
                source: "window.__rswNativeApp = true;",
                injectionTime: .atDocumentStart,
                forMainFrameOnly: true
            )
        )

        bridge.controller = self
        configuration.userContentController.add(bridge, name: "rustudioSave")
        configuration.userContentController.add(bridge, name: "rustudioOpen")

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
        // Keep the page fixed. WebKit 16 still dispatches wheel events to the
        // page with scrolling disabled, so a mouse wheel and trackpad scroll
        // reach egui.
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
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(applicationDidBecomeActive),
            name: UIApplication.didBecomeActiveNotification,
            object: nil
        )
        startBundledWeb(webView)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    override var prefersStatusBarHidden: Bool { true }

    override var prefersHomeIndicatorAutoHidden: Bool { true }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        focusWebInput()
    }

    @objc private func applicationDidBecomeActive() {
        focusWebInput()
    }

    /// Makes the web view the first responder so a hardware keyboard reaches
    /// the page, and gives the canvas DOM focus so eframe accepts key events.
    /// A connected mouse or trackpad then uses the page's pointer events.
    private func focusWebInput() {
        guard webView != nil else { return }
        _ = webView.becomeFirstResponder()
        webView.evaluateJavaScript(
            "window.__rswFocusCanvas && window.__rswFocusCanvas();",
            completionHandler: nil
        )
    }

    private func startBundledWeb(_ webView: WKWebView) {
        guard let root = Bundle.main.url(forResource: "web", withExtension: nil) else {
            showFatal("The bundled web app is missing. Rebuild the app with ios/bundle.sh.")
            return
        }

        let server = LocalWebServer(
            root: root,
            preferredPort: LocalWebServer.stablePort
        )
        do {
            let port = try server.start()
            self.server = server
            guard let url = URL(string: "http://127.0.0.1:\(port)/?webgl=1") else {
                showFatal("Could not make the local web address.")
                return
            }
            homeURL = url
            webView.load(URLRequest(url: url))
        } catch {
            showFatal(
                "The local web server did not start: \(error.localizedDescription)\n\n"
                    + "Port \(LocalWebServer.stablePort) is needed to keep your saved "
                    + "assets and account. Close the app that uses it, then open Rustudio again."
            )
        }
    }

    private func showFatal(_ message: String) {
        let label = UILabel()
        label.text = "Rustudio could not start.\n\n\(message)"
        label.numberOfLines = 0
        label.textAlignment = .center
        label.textColor = .white
        label.font = .preferredFont(forTextStyle: .body)
        label.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            label.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 24),
            label.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -24),
        ])
    }

    // MARK: - Files app

    /// A `.rbxl` and friends opened from the Files app or another app.
    func openExternalFile(_ url: URL) {
        loadViewIfNeeded()
        readPickedFile(url)
    }

    private func handleScriptMessage(_ message: WKScriptMessage) {
        if !Thread.isMainThread {
            DispatchQueue.main.async { [weak self] in
                self?.handleScriptMessage(message)
            }
            return
        }

        switch message.name {
        case "rustudioSave":
            guard let body = message.body as? [String: Any],
                  let name = body["name"] as? String,
                  let token = body["token"] as? String else {
                return
            }
            presentSavePicker(name: name, token: token)
        case "rustudioOpen":
            presentOpenPicker()
        default:
            break
        }
    }

    private func presentSavePicker(name: String, token: String) {
        guard presentedViewController == nil else { return }
        guard let file = LocalWebServer.stagedFile(token: token, name: name),
              FileManager.default.fileExists(atPath: file.path) else {
            showMessage("The file could not be prepared.")
            return
        }
        let picker = UIDocumentPickerViewController(forExporting: [file], asCopy: true)
        picker.delegate = self
        present(picker, animated: true)
    }

    private func presentOpenPicker() {
        guard presentedViewController == nil else { return }
        let extensions = ["rbxl", "rbxlx", "rbxm", "rbxmx"]
        let types = extensions.compactMap { UTType(filenameExtension: $0) }
        let picker = UIDocumentPickerViewController(
            forOpeningContentTypes: types.isEmpty ? [.data] : types,
            asCopy: true
        )
        picker.delegate = self
        picker.allowsMultipleSelection = false
        openPicker = picker
        present(picker, animated: true)
    }

    private func readPickedFile(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        DispatchQueue.global(qos: .userInitiated).async {
            let data = try? Data(contentsOf: url)
            if scoped {
                url.stopAccessingSecurityScopedResource()
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                guard let data else {
                    self.showMessage("Rustudio could not read that file.")
                    return
                }
                self.pendingOpen = (url.lastPathComponent, data)
                self.deliverPendingOpenIfReady()
            }
        }
    }

    private func deliverPendingOpenIfReady() {
        guard pageReady, let (name, data) = pendingOpen else { return }
        pendingOpen = nil

        let script = "window.__rswOpenFileBase64(\(Self.javaScriptString(name)), "
            + "\(Self.javaScriptString(data.base64EncodedString())));"
        webView.evaluateJavaScript(script) { [weak self] _, error in
            guard error != nil, let self else { return }
            self.pendingOpen = (name, data)
            self.showMessage("Rustudio could not open that file. Try again.")
        }
    }

    private static func javaScriptString(_ value: String) -> String {
        guard let data = try? JSONSerialization.data(
            withJSONObject: value,
            options: .fragmentsAllowed
        ), let text = String(data: data, encoding: .utf8) else {
            return "\"\""
        }
        return text
    }

    private func showMessage(_ text: String) {
        guard presentedViewController == nil else { return }
        let alert = UIAlertController(title: "Rustudio", message: text, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default) { [weak self] _ in
            self?.focusWebInput()
        })
        present(alert, animated: true)
    }

    func documentPicker(
        _ controller: UIDocumentPickerViewController,
        didPickDocumentsAt urls: [URL]
    ) {
        focusWebInput()
        guard controller === openPicker else { return }
        openPicker = nil
        guard let url = urls.first else { return }
        readPickedFile(url)
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        if controller === openPicker {
            openPicker = nil
        }
        focusWebInput()
    }

    // MARK: - Navigation

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        pageReady = false
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        retries = 0
        pageReady = true
        focusWebInput()
        deliverPendingOpenIfReady()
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
        guard retries < 3, let homeURL else { return }
        retries += 1
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
            guard let self else { return }
            self.webView.load(URLRequest(url: homeURL))
        }
    }

    // target="_blank" links and window.open() stay in the app for local pages.
    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if let url = navigationAction.request.url {
            if url.host == "127.0.0.1" || url.host == "localhost" {
                webView.load(navigationAction.request)
            } else {
                UIApplication.shared.open(url, options: [:], completionHandler: nil)
            }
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
        if scheme == "http" || scheme == "https" {
            if url.host == "127.0.0.1" || url.host == "localhost" {
                decisionHandler(.allow)
            } else {
                UIApplication.shared.open(url, options: [:], completionHandler: nil)
                decisionHandler(.cancel)
            }
        } else if scheme == "about" || scheme == "data" || scheme == "blob" {
            decisionHandler(.allow)
        } else {
            UIApplication.shared.open(url, options: [:], completionHandler: nil)
            decisionHandler(.cancel)
        }
    }
}
