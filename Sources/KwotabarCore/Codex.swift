import Foundation

// Codex (OpenAI) usage, read from the Codex program that comes with the ChatGPT app or the Codex tool.
// Kwotabar asks Codex itself; it never reads Codex's login files or tokens.

/// One Codex limit window, such as the weekly limit.
public struct CodexWindow: Equatable, Sendable {
    public enum Kind: Equatable, Sendable { case fiveHour, weekly, other }

    public var usedPercent: Double
    public var durationMinutes: Int?
    public var resetsAt: Date?
    public var kind: Kind

    public init(usedPercent: Double, durationMinutes: Int?, resetsAt: Date?, kind: Kind) {
        self.usedPercent = usedPercent
        self.durationMinutes = durationMinutes
        self.resetsAt = resetsAt
        self.kind = kind
    }

    /// "Weekly", "5-hour", "30-day".
    public var name: String {
        switch kind {
        case .fiveHour: return "5-hour"
        case .weekly: return "Weekly"
        case .other:
            guard let m = durationMinutes, m > 0 else { return "Usage" }
            if m % 1_440 == 0 { return "\(m / 1_440)-day" }
            if m % 60 == 0 { return "\(m / 60)-hour" }
            return "\(m)-minute"
        }
    }

    /// 0…100, clamped.
    public var used: Double { min(100, max(0, usedPercent)) }

    /// The percentage to show: what's left (100 − used) or what's used.
    public func percent(_ style: AmountStyle) -> Double { style == .left ? 100 - used : used }

    /// How full a bar or ring should be (0…1).
    public func fill(_ style: AmountStyle) -> Double { DuetCredit.fill(usedFraction: used / 100, style) }

    static func kind(minutes: Int?, index: Int, count: Int) -> Kind {
        if let m = minutes {
            if m == 300 { return .fiveHour }
            if (10_000...10_200).contains(m) { return .weekly }
            return .other
        }
        // Older answers had no durations: the first window was the 5-hour one, the second the weekly one.
        if count == 2 { return index == 0 ? .fiveHour : .weekly }
        return .other
    }
}

/// A named group of windows ("codex" is the main one; there can be model-specific ones).
public struct CodexLimit: Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String?
    public var windows: [CodexWindow]
    /// Set by Codex when this limit has been reached.
    public var reachedType: String?

    public init(id: String, name: String?, windows: [CodexWindow], reachedType: String?) {
        self.id = id
        self.name = name
        self.windows = windows
        self.reachedType = reachedType
    }

    public var displayName: String {
        if let name, !name.isEmpty { return name }
        return id.split(separator: "_").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }
}

public struct CodexCredits: Equatable, Sendable {
    public var hasCredits: Bool?
    public var unlimited: Bool?
    public var balance: Double?
}

/// A free "reset your limits" credit OpenAI sometimes grants. Kwotabar only shows it; it never uses it.
public struct CodexResetCredit: Equatable, Sendable {
    public var title: String?
    public var expiresAt: Date?
}

public struct CodexSnapshot: Equatable, Sendable {
    public var plan: String?
    public var main: CodexLimit?
    public var others: [CodexLimit]
    public var credits: CodexCredits?
    public var freeResets: [CodexResetCredit]
    public var freeResetCount: Int
    /// False when Codex says ordinary use isn't allowed right now.
    public var usageAllowed: Bool?

    public init(plan: String? = nil, main: CodexLimit? = nil, others: [CodexLimit] = [], credits: CodexCredits? = nil,
                freeResets: [CodexResetCredit] = [], freeResetCount: Int = 0, usageAllowed: Bool? = nil) {
        self.plan = plan
        self.main = main
        self.others = others
        self.credits = credits
        self.freeResets = freeResets
        self.freeResetCount = freeResetCount
        self.usageAllowed = usageAllowed
    }

    public var fiveHour: CodexWindow? { main?.windows.first { $0.kind == .fiveHour } }
    public var weekly: CodexWindow? { main?.windows.first { $0.kind == .weekly } }

    /// Windows in display order: weekly first, then 5-hour, then anything else.
    public var windows: [CodexWindow] {
        let order: [CodexWindow.Kind] = [.weekly, .fiveHour, .other]
        return (main?.windows ?? []).sorted { order.firstIndex(of: $0.kind)! < order.firstIndex(of: $1.kind)! }
    }

    /// The window closest to its limit. The menu bar ring shows this one.
    public var mostUsed: CodexWindow? {
        windows.max { $0.used < $1.used }
    }

    public var limitReached: Bool { main?.reachedType != nil }

    /// The soonest expiry among the free resets that are still available.
    public var nextFreeResetExpiry: Date? { freeResets.compactMap(\.expiresAt).min() }

    /// "Pro Lite", "Plus", …
    public var planName: String? {
        guard let p = plan?.lowercased(), !p.isEmpty, p != "unknown" else { return nil }
        let known = ["free": "Free", "go": "Go", "plus": "Plus", "pro": "Pro", "prolite": "Pro Lite", "promax": "Pro Max",
                     "team": "Team", "business": "Business", "enterprise": "Enterprise", "edu": "Edu"]
        if let k = known[p] { return k }
        return p.split(separator: "_").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }

    /// Short text for the menu bar: "99%" (left) or "1%" (used).
    public func menuText(_ style: AmountStyle) -> String {
        guard let w = mostUsed else { return "—" }
        return Fmt.percent(w.percent(style))
    }
}

public enum CodexParser {
    /// Reads the `result` of Codex's `account/rateLimits/read` answer. Nil if the main limit isn't there.
    public static func parse(_ result: JSONObject) -> CodexSnapshot? {
        let byID = result.obj("rateLimitsByLimitId")
        guard let mainObj = byID?.obj("codex") ?? result.obj("rateLimits") else { return nil }
        guard let main = limit(mainObj, fallbackID: "codex") else { return nil }

        var others: [CodexLimit] = []
        if let byID {
            for key in byID.keys.sorted() where key != main.id {
                if let o = byID.obj(key), let l = limit(o, fallbackID: key), !l.windows.isEmpty { others.append(l) }
            }
        }

        var credits: CodexCredits?
        if let c = mainObj.obj("credits") {
            credits = CodexCredits(hasCredits: c.bool("hasCredits"), unlimited: c.bool("unlimited"), balance: c.num("balance"))
        }

        var resets: [CodexResetCredit] = []
        var resetCount = 0
        if let r = result.obj("rateLimitResetCredits") {
            let rows = (r.objs("credits") ?? []).filter { ($0.str("status") ?? "available") == "available" }
            resets = rows.map { CodexResetCredit(title: $0.str("title"), expiresAt: unixDate($0.num("expiresAt"))) }
            resetCount = r.num("availableCount").map { Int($0) } ?? resets.count
        }

        return CodexSnapshot(plan: mainObj.str("planType"), main: main, others: others, credits: credits,
                             freeResets: resets, freeResetCount: resetCount, usageAllowed: result.bool("ordinaryUsageAllowed"))
    }

    static func limit(_ o: JSONObject, fallbackID: String) -> CodexLimit? {
        let raw = [o.obj("primary"), o.obj("secondary")].compactMap { $0 }
        var windows: [CodexWindow] = []
        for (i, w) in raw.enumerated() {
            guard let used = w.num("usedPercent") else { continue }
            let minutes = w.num("windowDurationMins").map { Int($0) }
            windows.append(CodexWindow(usedPercent: used, durationMinutes: minutes, resetsAt: unixDate(w.num("resetsAt")),
                                       kind: CodexWindow.kind(minutes: minutes, index: i, count: raw.count)))
        }
        // A limit object with neither window nor a known shape isn't something we understand.
        if windows.isEmpty, !o.has("primary"), !o.has("secondary") { return nil }
        return CodexLimit(id: o.str("limitId") ?? fallbackID, name: o.str("limitName"), windows: windows,
                          reachedType: o.str("rateLimitReachedType"))
    }

    static func unixDate(_ seconds: Double?) -> Date? {
        guard let s = seconds, s > 0 else { return nil }
        return Date(timeIntervalSince1970: s)
    }
}

/// What came back from asking Codex.
public enum CodexOutcome: Equatable, Sendable {
    case ok(CodexSnapshot)
    case signedOut
    case unreadable
    case failed(String)
}

/// The messages Kwotabar exchanges with Codex (one JSON object per line).
public enum CodexRPC {
    /// The only things Kwotabar ever sends Codex. Codex also accepts commands that change things
    /// (sign out, use a free reset, start work); those can't be sent from this app.
    public static let allowedMethods: Set<String> = ["initialize", "initialized", "account/rateLimits/read"]

    public struct NotAllowed: Error, Equatable { public let method: String }

    /// One line to send. Requests have an id; notifications (like "initialized") don't.
    public static func message(id: Int?, method: String, params: Any? = nil) throws -> Data {
        guard allowedMethods.contains(method) else { throw NotAllowed(method: method) }
        var o: [String: Any] = ["jsonrpc": "2.0", "method": method]
        if let id { o["id"] = id }
        if let params { o["params"] = params }
        var data = try JSONSerialization.data(withJSONObject: o, options: [.sortedKeys])
        data.append(0x0A)
        return data
    }

    public static func initialize(id: Int, version: String) throws -> Data {
        try message(id: id, method: "initialize",
                    params: ["clientInfo": ["name": "kwotabar", "title": "Kwotabar", "version": version]])
    }

    public enum Reply: Equatable {
        case result(Data)
        case error(code: Int?, message: String)
    }

    /// The reply to request `id` if this line is one; nil for anything else (Codex also sends notices).
    public static func reply(to id: Int, line: Data) -> Reply? {
        guard let o = JSON.object(from: line), let got = o.num("id"), Int(got) == id else { return nil }
        if let e = o.obj("error") {
            return .error(code: e.num("code").map { Int($0) }, message: e.str("message") ?? "unknown error")
        }
        guard let r = o.obj("result"), let data = try? JSONSerialization.data(withJSONObject: r) else {
            return .error(code: nil, message: "empty answer")
        }
        return .result(data)
    }

    /// Turns the reply to `account/rateLimits/read` into an outcome.
    public static func outcome(_ reply: Reply) -> CodexOutcome {
        switch reply {
        case .result(let data):
            guard let o = JSON.object(from: data), let s = CodexParser.parse(o) else { return .unreadable }
            return .ok(s)
        case .error(_, let message):
            let m = message.lowercased()
            let signedOutWords = ["authentication required", "not logged in", "not signed in", "login required",
                                  "log in", "sign in", "unauthorized", "auth"]
            if signedOutWords.contains(where: m.contains) { return .signedOut }
            return .failed("Codex said: " + String(message.prefix(120)))
        }
    }
}

/// What looking for Codex found.
public enum CodexSearch: Equatable {
    /// A Codex that runs on this Mac.
    case found(String)
    /// Only a Codex made for the other kind of Mac chip, so it can't run here.
    case cantRun(String)
    case missing

    /// The Codex to run, if there is one.
    public var program: String? {
        if case .found(let path) = self { return path }
        return nil
    }

    /// The Codex that was found, even one that can't run here.
    public var path: String? {
        switch self {
        case .found(let path), .cantRun(let path): return path
        case .missing: return nil
        }
    }
}

/// Where the Codex program can be. The one inside the ChatGPT app comes first.
public enum CodexLocator {
    /// The app IDs of OpenAI's Mac apps that carry Codex inside. macOS knows where these
    /// are installed, whatever the app is called and whichever folder it is in.
    public static let appIDs = ["com.openai.codex", "com.openai.chat"]

    /// Where Codex sits inside the ChatGPT app or the Codex app.
    public static let insideApp = ["Contents/Resources/codex-cli/bin/codex", "Contents/Resources/codex"]

    public static func candidates(home: String, apps: [String] = []) -> [String] {
        var list = [
            "/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex",
            home + "/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex",
            "/Applications/Codex.app/Contents/Resources/codex",
            home + "/Applications/Codex.app/Contents/Resources/codex",
            "/opt/homebrew/bin/codex",
            "/usr/local/bin/codex",
            home + "/.local/bin/codex",
            home + "/.npm-global/bin/codex",
            home + "/.bun/bin/codex",
            home + "/.volta/bin/codex",
        ]
        // Apps macOS knows about anywhere else, skipping ones in the Trash.
        for app in apps where !app.contains("/.Trash/") {
            for inside in insideApp {
                let path = (app as NSString).appendingPathComponent(inside)
                if !list.contains(path) { list.append(path) }
            }
        }
        return list
    }

    /// The folders to watch for a new Codex: where apps and command-line tools get installed.
    /// Folders that don't exist yet are fine; macOS reports them once they appear.
    public static func watchFolders(home: String = NSHomeDirectory()) -> [String] {
        var folders: [String] = []
        for path in candidates(home: home) {
            let folder: String
            if let range = path.range(of: ".app/") {
                folder = (String(path[..<range.lowerBound]) as NSString).deletingLastPathComponent
            } else {
                folder = (path as NSString).deletingLastPathComponent
            }
            if !folders.contains(folder) { folders.append(folder) }
        }
        folders.append(home + "/.nvm/versions/node")
        return folders
    }

    /// Looks for a Codex that runs on this Mac, in the usual places first.
    public static func search(home: String = NSHomeDirectory(),
                              apps: [String] = [],
                              isExecutable: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) },
                              runsHere: (String) -> Bool = { CodexChip.runsHere($0) }) -> CodexSearch {
        // Installed with npm under nvm: one folder per Node version, newest first.
        let nvm = home + "/.nvm/versions/node"
        let versions = (try? FileManager.default.contentsOfDirectory(atPath: nvm)) ?? []
        let nvmPaths = versions.sorted { $0.compare($1, options: .numeric) == .orderedDescending }
            .map { "\(nvm)/\($0)/bin/codex" }
        var wrongChip: String?
        for path in candidates(home: home, apps: apps) + nvmPaths where isExecutable(path) {
            if runsHere(path) { return .found(path) }
            if wrongChip == nil { wrongChip = path }
        }
        return wrongChip.map { .cantRun($0) } ?? .missing
    }

    public static func find(home: String = NSHomeDirectory(),
                            isExecutable: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }) -> String? {
        search(home: home, isExecutable: isExecutable, runsHere: { _ in true }).program
    }
}

/// Which kind of Mac chip a Codex program is made for. Reads only the first bytes of
/// the program file, which say which chips it contains.
public enum CodexChip {
    public static let intel = "x86_64"
    public static let apple = "arm64"

    /// Whether this Mac has an Apple chip (true even when Kwotabar runs under Rosetta).
    public static var macHasAppleChip: Bool {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname("hw.optional.arm64", &value, &size, nil, 0) == 0 && value == 1
    }

    /// Whether the Codex at `path` can run on this Mac. When it can't tell, it says yes.
    public static func runsHere(_ path: String, appleChip: Bool = macHasAppleChip) -> Bool {
        guard let program = programFile(for: path), let chips = chips(ofFileAt: program) else { return true }
        // Apple-chip Macs run Intel programs too, with Rosetta.
        return chips.contains(intel) || (appleChip && chips.contains(apple))
    }

    /// The actual program behind `path`. The Codex inside the ChatGPT app is a small script
    /// that starts the real program a little deeper in the app.
    public static func programFile(for path: String) -> String? {
        let resolved = (path as NSString).resolvingSymlinksInPath
        if chips(ofFileAt: resolved) != nil { return resolved }
        let bin = (resolved as NSString).deletingLastPathComponent
        let inner = ((bin as NSString).appendingPathComponent("../CodexCLI.app/Contents/MacOS/codex") as NSString).standardizingPath
        return FileManager.default.fileExists(atPath: inner) ? inner : nil
    }

    /// The chips a program file contains, or nil when it isn't a Mac program (a script, say).
    public static func chips(ofFileAt path: String) -> Set<String>? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 4096) else { return nil }
        return chips(header: [UInt8](data))
    }

    public static func chips(header b: [UInt8]) -> Set<String>? {
        func le32(_ i: Int) -> UInt32? {
            guard i + 4 <= b.count else { return nil }
            return UInt32(b[i]) | UInt32(b[i + 1]) << 8 | UInt32(b[i + 2]) << 16 | UInt32(b[i + 3]) << 24
        }
        func be32(_ i: Int) -> UInt32? {
            guard i + 4 <= b.count else { return nil }
            return UInt32(b[i]) << 24 | UInt32(b[i + 1]) << 16 | UInt32(b[i + 2]) << 8 | UInt32(b[i + 3])
        }
        func name(_ cpu: UInt32) -> String? {
            switch cpu {
            case 0x0100_0007: return intel
            case 0x0100_000C: return apple
            default: return nil
            }
        }
        guard let magic = be32(0) else { return nil }
        switch magic {
        case 0xCFFA_EDFE, 0xCEFA_EDFE:  // a program for one chip
            guard let cpu = le32(4) else { return nil }
            return Set([name(cpu)].compactMap { $0 })
        case 0xCAFE_BABE, 0xCAFE_BABF:  // a universal program, for several chips
            guard let count = be32(4), count > 0, count < 16 else { return nil }
            let size = magic == 0xCAFE_BABE ? 20 : 32
            let cpus = (0..<Int(count)).compactMap { be32(8 + $0 * size) }
            return Set(cpus.compactMap(name))
        default:
            return nil
        }
    }
}
