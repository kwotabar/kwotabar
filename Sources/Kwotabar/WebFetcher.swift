import Foundation
import WebKit
import KwotabarCore

enum WebFetchError: LocalizedError {
    case pageNotReady
    case badResult
    case network(String)

    var errorDescription: String? {
        switch self {
        case .pageNotReady: return "Couldn't reach claude.ai"
        case .badResult: return "Unexpected answer from claude.ai"
        case .network(let m): return m
        }
    }
}

/// Shared web settings for the hidden fetcher and the sign-in window. Both use the app's own
/// persistent website data store, so the Claude session stays inside WebKit.
enum WebSetup {
    /// A Safari user agent, so sign-in providers treat the window like Safari.
    static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"

    @MainActor
    static func configuration() -> WKWebViewConfiguration {
        let c = WKWebViewConfiguration()
        c.websiteDataStore = .default()
        return c
    }

    /// The only JavaScript the app runs on claude.ai: one same-origin GET, returning status and body.
    static let getScript = """
    if (location.origin !== 'https://claude.ai') { return { notReady: true }; }
    const ctrl = new AbortController();
    const timer = setTimeout(() => ctrl.abort(), 30000);
    try {
      const r = await fetch(path, { method: 'GET', credentials: 'include', cache: 'no-store',
                                    headers: { 'Accept': 'application/json' }, signal: ctrl.signal });
      const body = await r.text();
      return { status: r.status, url: r.url, redirected: r.redirected,
               contentType: r.headers.get('content-type') || '', body: body };
    } finally {
      clearTimeout(timer);
    }
    """

    @MainActor
    static func get(_ path: String, in webView: WKWebView) async throws -> RawResponse? {
        let value: Any?
        do {
            value = try await webView.callAsyncJavaScript(getScript, arguments: ["path": path], in: nil, contentWorld: .defaultClient)
        } catch {
            throw WebFetchError.network("Couldn't reach claude.ai")
        }
        guard let dict = value as? [String: Any] else { throw WebFetchError.badResult }
        if dict["notReady"] != nil { return nil }
        guard let status = (dict["status"] as? NSNumber)?.intValue else { throw WebFetchError.badResult }
        return RawResponse(status: status,
                           url: dict["url"] as? String ?? "",
                           redirected: (dict["redirected"] as? NSNumber)?.boolValue ?? false,
                           contentType: dict["contentType"] as? String ?? "",
                           body: Data((dict["body"] as? String ?? "").utf8))
    }
}

/// A hidden web view that sits on a claude.ai page and runs GET requests from inside it.
@MainActor
final class ClaudeWebFetcher: NSObject, WKNavigationDelegate {
    /// A light claude.ai page with no app code on it (one of the two endpoints the app reads).
    private static let homeURL = URL(string: "https://claude.ai/api/organizations")!

    private let webView: WKWebView
    private var loaded = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    override init() {
        webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 400, height: 300), configuration: WebSetup.configuration())
        super.init()
        webView.customUserAgent = WebSetup.userAgent
        webView.navigationDelegate = self
        reloadPage()
    }

    func reloadPage() {
        loaded = false
        webView.load(URLRequest(url: Self.homeURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30))
    }

    /// GET a same-origin path such as "/api/organizations".
    func get(_ path: String) async throws -> RawResponse {
        for attempt in 0..<2 {
            await waitUntilLoaded(timeout: 30)
            if let r = try await WebSetup.get(path, in: webView) {
                log.notice("GET \(path.hasSuffix("/usage") ? "usage" : "organizations", privacy: .public) -> \(r.status, privacy: .public)")
                return r
            }
            if attempt == 0 { reloadPage() }
        }
        throw WebFetchError.pageNotReady
    }

    private func waitUntilLoaded(timeout: TimeInterval) async {
        if loaded { return }
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            waiters.append(c)
            DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { [weak self] in self?.finishWaiting() }
        }
    }

    private func finishWaiting() {
        let w = waiters
        waiters.removeAll()
        w.forEach { $0.resume() }
    }

    // Navigation: the hidden view's page stays on claude.ai (frames inside it, such as Cloudflare's
    // connection check, may load from elsewhere).
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        if let frame = action.targetFrame, !frame.isMainFrame { return .allow }
        guard let host = action.request.url?.host?.lowercased() else { return .cancel }
        return (host == "claude.ai" || host.hasSuffix(".claude.ai") || action.request.url?.scheme == "about") ? .allow : .cancel
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loaded = true
        finishWaiting()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        loaded = true
        finishWaiting()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        loaded = true
        finishWaiting()
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        reloadPage()
    }
}
