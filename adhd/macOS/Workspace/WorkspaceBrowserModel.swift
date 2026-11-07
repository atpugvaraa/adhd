#if os(macOS)
import AppKit
import Combine
import Foundation
import WebKit

/// One browser tab's page state and its WebKit view lifecycle.
///
/// Keeping the WKWebView with the tab preserves its back/forward list and
/// in-flight page state while the user switches between workspace modules.
@MainActor
final class WorkspaceBrowserTab: ObservableObject, Identifiable {
    let id = UUID()
    let browser: WorkspaceBrowserModel
    @Published private(set) var title = "New Tab"
    private var titleObservation: AnyCancellable?

    init() {
        let browser = WorkspaceBrowserModel()
        self.browser = browser
        titleObservation = browser.$pageTitle.sink { [weak self] title in
            self?.title = title
        }
    }
}

@MainActor
final class WorkspaceBrowserModel: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
    @Published var addressText = ""
    @Published private(set) var pageTitle = "New Tab"
    @Published private(set) var canGoBack = false
    @Published private(set) var canGoForward = false
    @Published private(set) var isLoading = false
    @Published private(set) var estimatedProgress = 0.0
    @Published private(set) var navigationError: String?

    private(set) var webView: WKWebView?
    private var progressObservation: NSKeyValueObservation?
    private var currentURL: URL?

    /// Creates a tab-local WebView with the browser's shared persistent profile.
    func makeWebView() -> WKWebView {
        if let webView {
            configureDelegates(for: webView)
            return webView
        }

        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        configuration.mediaTypesRequiringUserActionForPlayback = .all
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false

        let view = WKWebView(frame: .zero, configuration: configuration)
        view.allowsBackForwardNavigationGestures = true
        configureDelegates(for: view)
        webView = view

        progressObservation = view.observe(\.estimatedProgress, options: [.initial, .new]) { [weak self] observedView, _ in
            let progress = observedView.estimatedProgress
            Task { @MainActor [weak self] in
                self?.estimatedProgress = progress
            }
        }

        if let currentURL {
            view.load(URLRequest(url: currentURL))
        }
        PerfLog.mark("workspace-browser-webview-created")
        return view
    }

    func detach(_ view: WKWebView) {
        guard webView === view else { return }
        view.stopLoading()
        view.navigationDelegate = nil
        view.uiDelegate = nil
        progressObservation = nil
        webView = nil
        isLoading = false
        PerfLog.mark("workspace-browser-webview-detached")
    }

    /// Ends the tab now. Dropping the reference alone left the page (audio,
    /// timers, scripts) running until SwiftUI released the view, which could be
    /// as late as the Workspace window closing; so stop media and swap the page
    /// for an empty one before letting the view go.
    func close() {
        if let webView {
            webView.pauseAllMediaPlayback()
            webView.closeAllMediaPresentations {}
            webView.stopLoading()
            webView.loadHTMLString("", baseURL: nil)
            webView.removeFromSuperview()
            detach(webView)
        }
        currentURL = nil
        navigationError = nil
        PerfLog.mark("workspace-browser-tab-closed-page-torn-down")
    }

    func submitAddress() {
        let text = addressText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }

        if let url = Self.webURL(from: text) {
            navigate(to: url)
        } else {
            var components = URLComponents(string: "https://www.google.com/search")!
            components.queryItems = [URLQueryItem(name: "q", value: text)]
            if let url = components.url { navigate(to: url) }
        }
    }

    func navigate(to url: URL) {
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host != nil else {
            navigationError = "Enter a website address or search term."
            return
        }
        currentURL = url
        addressText = url.absoluteString
        pageTitle = url.host() ?? url.absoluteString
        navigationError = nil
        isLoading = true
        estimatedProgress = 0
        PerfLog.mark("workspace-browser-navigation-requested host=\(url.host() ?? "unknown")")
        let request = URLRequest(url: url)
        if let webView {
            _ = webView.load(request)
        } else {
            // makeWebView loads currentURL when this is a URL-routed new tab.
            _ = makeWebView()
        }
        updateNavigationState()
    }

    func goBack() { webView?.goBack() }
    func goForward() { webView?.goForward() }
    func reload() { webView?.reload() }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url,
              let scheme = url.scheme?.lowercased() else {
            decisionHandler(.cancel)
            return
        }

        if ["http", "https", "about", "file", "data", "blob"].contains(scheme) {
            decisionHandler(.allow)
        } else {
            decisionHandler(.cancel)
            NSWorkspace.shared.open(url)
        }
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        isLoading = true
        navigationError = nil
        updateNavigationState()
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        currentURL = webView.url
        addressText = webView.url?.absoluteString ?? addressText
        updateNavigationState()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        currentURL = webView.url
        addressText = webView.url?.absoluteString ?? addressText
        pageTitle = webView.title ?? webView.url?.host() ?? "Browser"
        isLoading = false
        estimatedProgress = 1
        navigationError = nil
        updateNavigationState()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        record(error: error)
        updateNavigationState()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        record(error: error)
        updateNavigationState()
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard let currentURL else { return }
        PerfLog.warning("workspace-browser-content-process-terminated; reloading current page")
        webView.load(URLRequest(url: currentURL))
    }

    /// WebKit sends target=_blank here; keep navigation in this tab for now.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard navigationAction.targetFrame == nil else { return nil }
        if let url = navigationAction.request.url, ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
            navigate(to: url)
        }
        return nil
    }

    private func configureDelegates(for webView: WKWebView) {
        webView.navigationDelegate = self
        webView.uiDelegate = self
    }

    private func record(error: Error) {
        let nsError = error as NSError
        guard nsError.code != NSURLErrorCancelled else { return }
        isLoading = false
        estimatedProgress = 0
        navigationError = error.localizedDescription
        PerfLog.error("workspace-browser-navigation-failed: \(error.localizedDescription)")
    }

    private func updateNavigationState() {
        canGoBack = webView?.canGoBack ?? false
        canGoForward = webView?.canGoForward ?? false
    }

    private static func webURL(from text: String) -> URL? {
        if let candidate = URL(string: text),
           let scheme = candidate.scheme?.lowercased(),
           ["http", "https"].contains(scheme),
           candidate.host != nil {
            return candidate
        }

        guard text.contains("."), !text.contains(where: \.isWhitespace) else { return nil }
        return URL(string: "https://\(text)")
    }
}
#endif
