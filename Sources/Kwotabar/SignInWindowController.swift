import AppKit
import SwiftUI
import WebKit
import KwotabarCore

/// The app's own sign-in window: claude.ai's normal login page in a web view.
/// The app never reads what you type here; it only checks afterwards whether claude.ai says you're signed in.
@MainActor
final class SignInWindowController: NSWindowController, NSWindowDelegate, WKNavigationDelegate, WKUIDelegate {
    private let webView: WKWebView
    private let onSignedIn: () -> Void
    private var popups: [NSWindow] = []
    private var urlObservation: NSKeyValueObservation?
    private var lastCheck = Date.distantPast
    private var checking = false
    private var finished = false
    var onClose: (() -> Void)?

    init(onSignedIn: @escaping () -> Void) {
        self.onSignedIn = onSignedIn
        webView = WKWebView(frame: .zero, configuration: WebSetup.configuration())
        webView.customUserAgent = WebSetup.userAgent
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 760),
                              styleMask: [.titled, .closable, .resizable, .miniaturizable],
                              backing: .buffered, defer: false)
        window.title = "Sign in to Claude"
        window.minSize = NSSize(width: 420, height: 520)
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self

        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true

        let header = NSHostingView(rootView: SignInHeader(reload: { [weak self] in self?.webView.reload() }))
        let stack = NSStackView(views: [header, webView])
        stack.orientation = .vertical
        stack.spacing = 0
        stack.alignment = .leading
        header.setContentHuggingPriority(.required, for: .vertical)
        webView.translatesAutoresizingMaskIntoConstraints = false
        header.translatesAutoresizingMaskIntoConstraints = false
        window.contentView = stack
        NSLayoutConstraint.activate([
            header.widthAnchor.constraint(equalTo: stack.widthAnchor),
            webView.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
        window.center()

        urlObservation = webView.observe(\.url, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in self?.urlChanged() }
        }
        webView.load(URLRequest(url: Links.login))
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func show() {
        NSApp.activate()
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    // MARK: Detecting a finished sign-in

    private func urlChanged() {
        guard let url = webView.url, let host = url.host?.lowercased(), host == "claude.ai" else { return }
        let path = url.path.lowercased()
        let signInPages = ["/login", "/magic-link", "/verify", "/sso", "/oauth", "/auth", "/onboarding", "/invite"]
        if signInPages.contains(where: { path.hasPrefix($0) }) { return }
        checkSignedIn()
    }

    private func checkSignedIn() {
        guard !finished, !checking, Date().timeIntervalSince(lastCheck) > 3 else { return }
        checking = true
        lastCheck = Date()
        Task {
            defer { checking = false }
            // Give the page a moment to settle, then ask claude.ai (same GET the app uses).
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard let r = try? await WebSetup.get("/api/organizations", in: webView) else { return }
            if case .ok(let data) = FetchClassifier.classify(r), let orgs = OrganizationParser.parse(data), !orgs.isEmpty {
                finished = true
                onSignedIn()
                close()
            }
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        urlChanged()
    }

    // MARK: Pop-up windows (e.g. "Continue with Google")

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        let popupView = WKWebView(frame: .zero, configuration: configuration)
        popupView.customUserAgent = WebSetup.userAgent
        popupView.uiDelegate = self
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 640),
                         styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        w.title = "Sign in to Claude"
        w.isReleasedWhenClosed = false
        w.contentView = popupView
        if let parent = window {
            w.setFrameTopLeftPoint(NSPoint(x: parent.frame.minX + 40, y: parent.frame.maxY - 40))
        } else {
            w.center()
        }
        w.makeKeyAndOrderFront(nil)
        popups.append(w)
        return popupView
    }

    func webViewDidClose(_ webView: WKWebView) {
        if let w = popups.first(where: { $0.contentView === webView }) {
            w.close()
            popups.removeAll { $0 === w }
        }
        urlChanged()
    }

    func windowWillClose(_ notification: Notification) {
        popups.forEach { $0.close() }
        popups.removeAll()
        onClose?()
    }
}

private struct SignInHeader: View {
    let reload: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: "lock.shield").font(.title3).foregroundStyle(Theme.accent)
            Text("Sign in with your Claude account on Claude's own page. Kwotabar never sees your password. This window closes by itself when you're signed in.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button(action: reload) { Image(systemName: "arrow.clockwise") }
                .buttonStyle(.borderless)
                .help("Reload")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.bar)
    }
}
