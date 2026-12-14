import Foundation

/// What came back from a same-origin fetch run inside the web view.
public struct RawResponse: Equatable, Sendable {
    public var status: Int
    public var url: String
    public var redirected: Bool
    public var contentType: String
    public var body: Data

    public init(status: Int, url: String, redirected: Bool = false, contentType: String = "", body: Data) {
        self.status = status
        self.url = url
        self.redirected = redirected
        self.contentType = contentType
        self.body = body
    }
}

public enum FetchOutcome: Equatable, Sendable {
    /// 2xx with a JSON body.
    case ok(Data)
    /// Not signed in to Claude (401/403 or bounced to /login).
    case signedOut
    /// Cloudflare's "checking your browser" page. Temporary; try again later.
    case challenge
    /// Some other HTTP error (429, 5xx, ...).
    case httpError(Int)
    /// 2xx but not JSON: the format changed or something odd came back.
    case notJSON
}

public enum FetchClassifier {
    public static func classify(_ r: RawResponse) -> FetchOutcome {
        let lowerURL = r.url.lowercased()
        let bouncedToLogin = lowerURL.contains("/login") || lowerURL.contains("/magic-link")
        if bouncedToLogin && (r.redirected || !(200..<300).contains(r.status) || !isJSON(r)) {
            return .signedOut
        }
        switch r.status {
        case 401:
            return .signedOut
        case 403:
            return looksLikeChallenge(r) ? .challenge : .signedOut
        case 200..<300:
            if isJSON(r) { return .ok(r.body) }
            if looksLikeChallenge(r) { return .challenge }
            return .notJSON
        default:
            return looksLikeChallenge(r) ? .challenge : .httpError(r.status)
        }
    }

    static func isJSON(_ r: RawResponse) -> Bool {
        JSON.value(from: r.body) != nil
    }

    static func looksLikeChallenge(_ r: RawResponse) -> Bool {
        guard r.contentType.lowercased().contains("html") || !isJSON(r) else { return false }
        let text = String(decoding: r.body.prefix(20_000), as: UTF8.self).lowercased()
        return text.contains("challenge-platform") || text.contains("cf-chl") || text.contains("just a moment")
    }
}
