import AppKit
import Combine
import Network
import OSLog
import WebKit
import KwotabarCore

/// Owns the refresh loop: fetches, parses, saves history, sends alerts. Everything the UI shows comes from here.
/// Activity log: outcomes and status codes only. Never response bodies, cookies or account details.
let log = Logger(subsystem: "com.kwotabar.Kwotabar", category: "refresh")

@MainActor
final class UsageController: ObservableObject {
    enum Status: Equatable {
        case starting
        case ok
        case signedOut
        case offline
        case failed(String)
    }

    enum Reason: Equatable { case startup, timer, popover, manual, wake, online, signIn, settings }

    @Published private(set) var snapshot: UsageSnapshot?
    @Published private(set) var issues: [FormatIssue] = []
    @Published private(set) var unreadableResponse = false
    @Published private(set) var status: Status = .starting
    @Published private(set) var lastUpdated: Date?
    @Published private(set) var isRefreshing = false
    @Published private(set) var organizations: [Organization] = []
    @Published private(set) var qualifyingOrganizationIDs: Set<String> = []
    @Published private(set) var nextRefreshAt: Date?
    @Published private(set) var historyVersion = 0
    @Published private(set) var promotionEndsAt: Date?
    /// Ticks every 30 seconds so countdowns stay current.
    @Published private(set) var now = Date()

    let settings: AppSettings
    var notifier: Notifier?
    /// For the reminders and the weekly recap, which look at Codex's numbers too.
    weak var codex: CodexController?

    private let isPreview: Bool
    private var history: HistoryStore?
    private var previewHistory: [HistoryRecord] = []
    private var fetcher: ClaudeWebFetcher?
    private var refreshTimer: Timer?
    private var clockTimer: Timer?
    private var lastAttemptAt: Date?
    private var failures = 0
    private var lastPrune = Date.distantPast
    private var asleep = false
    private var online = true
    private var needsDiscovery = false
    private var pathMonitor: NWPathMonitor?
    private var alertState = AlertState()
    private var organizationUsage: [String: UsageParseResult] = [:]
    private var observers: [NSObjectProtocol] = []
    private var cancellables = Set<AnyCancellable>()

    private enum StoreKey {
        static let alerts = "alertState"
        static let promotionEnd = "lastKnownPromotionEnd"
    }

    static var supportDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Kwotabar", isDirectory: true)
    }

    init(settings: AppSettings) {
        self.settings = settings
        self.isPreview = false
        if let data = settings.data(StoreKey.alerts), let s = try? JSONDecoder().decode(AlertState.self, from: data) {
            alertState = s
        }
        promotionEndsAt = settings.date(StoreKey.promotionEnd)
        history = try? HistoryStore(url: Self.supportDirectory.appendingPathComponent("history.sqlite"))
        try? history?.prune()
    }

    /// A fixed, offline controller used to draw preview pictures.
    init(previewSnapshot: UsageSnapshot?, issues: [FormatIssue], now: Date, history: [HistoryRecord],
         status: Status = .ok, settings: AppSettings) {
        self.settings = settings
        self.isPreview = true
        self.snapshot = previewSnapshot
        self.issues = issues
        self.now = now
        self.lastUpdated = now.addingTimeInterval(-120)
        self.status = status
        self.previewHistory = history
        self.promotionEndsAt = previewSnapshot?.duet?.endsAt
        self.organizations = [Organization(id: "a", name: "Personal")]
    }

    // MARK: Lifecycle

    func start() {
        guard !isPreview else { return }
        fetcher = ClaudeWebFetcher()
        startClock()
        watchSleepAndNetwork()
        settings.$refreshMinutes.dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { self?.scheduleNext() }
        }.store(in: &cancellables)
        settings.$claudeEnabled.dropFirst().removeDuplicates().sink { [weak self] on in
            DispatchQueue.main.async {
                guard let self else { return }
                if on { self.refresh(.settings) } else { self.refreshTimer?.invalidate(); self.nextRefreshAt = nil }
            }
        }.store(in: &cancellables)
        refresh(.startup)
    }

    private func startClock() {
        clockTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        clockTimer?.tolerance = 5
    }

    private func tick() {
        now = Date()
        // Promotion-ending alerts, reminders and the recap don't depend on a fresh fetch.
        evaluateAlerts(snapshot: nil, signedOut: false, formatProblem: false)
        evaluateCoach()
    }

    private func watchSleepAndNetwork() {
        let nc = NSWorkspace.shared.notificationCenter
        observers.append(nc.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.goToSleep() }
        })
        observers.append(nc.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.wakeUp() }
        })
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let isOnline = path.status == .satisfied
            DispatchQueue.main.async { self?.setOnline(isOnline) }
        }
        monitor.start(queue: DispatchQueue(label: "Kwotabar.network"))
        pathMonitor = monitor
    }

    private func goToSleep() {
        asleep = true
        refreshTimer?.invalidate()
        nextRefreshAt = nil
    }

    private func wakeUp() {
        asleep = false
        now = Date()
        // Give the network a moment to come back.
        schedule(after: 20, reason: .wake)
    }

    private func setOnline(_ value: Bool) {
        guard value != online else { return }
        online = value
        if value {
            if status == .offline { status = snapshot == nil ? .starting : .ok }
            schedule(after: 3, reason: .online)
        } else {
            refreshTimer?.invalidate()
            nextRefreshAt = nil
            status = .offline
        }
    }

    // MARK: Refreshing

    var canRefreshNow: Bool {
        guard let last = lastAttemptAt else { return true }
        return Date().timeIntervalSince(last) >= 60
    }

    /// Asks for fresh numbers. Never runs more than once a minute, never while asleep or offline.
    func refresh(_ reason: Reason) {
        guard !isPreview, settings.claudeEnabled, !isRefreshing, !asleep else { return }
        let date = Date()
        if reason == .popover {
            if status == .signedOut { return }
            if let u = lastUpdated, date.timeIntervalSince(u) < 60 { return }
        }
        guard online else { status = .offline; return }
        if let last = lastAttemptAt, date.timeIntervalSince(last) < 60 {
            if reason == .manual || reason == .signIn || reason == .settings {
                schedule(after: 60 - date.timeIntervalSince(last) + 1, reason: reason)
            }
            return
        }
        Task { await performRefresh() }
    }

    /// Looks up the organizations again on the next refresh.
    func rediscoverOrganizations() {
        needsDiscovery = true
        refresh(.settings)
    }

    func selectOrganization(_ id: String) {
        guard id != settings.selectedOrganizationID else { return }
        settings.selectedOrganizationID = id
        rememberPlan(of: id)
        if let cached = organizationUsage[id] {
            apply(.usage(cached))
        } else {
            refresh(.settings)
        }
    }

    private enum Outcome {
        case usage(UsageParseResult)
        case signedOut
        case challenge
        case unreadable
        case failed(String)
    }

    private func performRefresh() async {
        guard let fetcher else { return }
        isRefreshing = true
        lastAttemptAt = Date()
        let outcome: Outcome
        do {
            // The organization list (and with it the plan) is read on the first check after each launch,
            // then only the chosen organization's usage.
            if let org = settings.selectedOrganizationID, !needsDiscovery, !organizations.isEmpty {
                outcome = try await fetchSelected(org, fetcher)
            } else {
                outcome = try await discover(fetcher)
            }
        } catch {
            outcome = .failed((error as? LocalizedError)?.errorDescription ?? "Couldn't reach claude.ai")
        }
        isRefreshing = false
        apply(outcome)
    }

    private func usagePath(_ org: String) -> String {
        "/api/organizations/\(org.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? org)/usage"
    }

    private func fetchSelected(_ org: String, _ fetcher: ClaudeWebFetcher) async throws -> Outcome {
        switch FetchClassifier.classify(try await fetcher.get(usagePath(org))) {
        case .ok(let data):
            guard let parsed = UsageParser.parse(data) else { return .unreadable }
            organizationUsage[org] = parsed
            return .usage(parsed)
        case .signedOut, .httpError(404):
            // Signed out, or this organization isn't available any more: the organizations list tells which.
            return try await discover(fetcher)
        case .challenge:
            return .challenge
        case .httpError(let code):
            return .failed(Self.describe(code))
        case .notJSON:
            return .unreadable
        }
    }

    private func discover(_ fetcher: ClaudeWebFetcher) async throws -> Outcome {
        switch FetchClassifier.classify(try await fetcher.get("/api/organizations")) {
        case .signedOut: return .signedOut
        case .challenge: return .challenge
        case .httpError(let code): return .failed(Self.describe(code))
        case .notJSON: return .unreadable
        case .ok(let data):
            guard let orgs = OrganizationParser.parse(data) else { return .unreadable }
            guard !orgs.isEmpty else { return .failed("No Claude organizations found for this login") }
            var candidates: [OrganizationCandidate] = []
            for org in orgs {
                var usage: UsageParseResult?
                if case .ok(let d) = FetchClassifier.classify(try await fetcher.get(usagePath(org.id))) {
                    usage = UsageParser.parse(d)
                }
                candidates.append(OrganizationCandidate(organization: org, usage: usage))
            }
            organizations = orgs
            qualifyingOrganizationIDs = Set(candidates.filter(\.qualifies).map(\.organization.id))
            organizationUsage = Dictionary(candidates.compactMap { c in c.usage.map { (c.organization.id, $0) } },
                                           uniquingKeysWith: { a, _ in a })
            needsDiscovery = false
            guard let chosen = OrganizationChooser.choose(candidates, remembered: settings.selectedOrganizationID),
                  let usage = organizationUsage[chosen] else {
                return .failed("Couldn't read usage for your Claude organizations")
            }
            if settings.selectedOrganizationID != chosen { settings.selectedOrganizationID = chosen }
            rememberPlan(of: chosen)
            return .usage(usage)
        }
    }

    /// Remembers the plan (Free, Pro, Max, Team…) of the organization being shown.
    private func rememberPlan(of id: String) {
        guard let org = organizations.first(where: { $0.id == id }) else { return }
        if settings.claudePlan != org.plan { settings.claudePlan = org.plan }
        if settings.claudePlanDetail != org.planDetail { settings.claudePlanDetail = org.planDetail }
        log.notice("plan: \(org.plan?.rawValue ?? "unknown", privacy: .public) (\(org.planDetail ?? "-", privacy: .public))")
    }

    private static func describe(_ code: Int) -> String {
        switch code {
        case 429: return "Claude asked Kwotabar to slow down"
        case 500...599: return "claude.ai is having trouble (error \(code))"
        default: return "claude.ai answered with error \(code)"
        }
    }

    private func apply(_ outcome: Outcome) {
        let date = Date()
        now = date
        switch outcome {
        case .usage(let p): log.notice("refresh ok; issues: \(p.issues.map(\.rawValue).joined(separator: ","), privacy: .public)")
        case .signedOut: log.notice("refresh: signed out")
        case .challenge: log.notice("refresh: connection check page")
        case .unreadable: log.notice("refresh: unreadable response")
        case .failed(let m): log.notice("refresh failed: \(m, privacy: .public)")
        }
        switch outcome {
        case .usage(let parsed):
            snapshot = parsed.snapshot
            issues = parsed.issues
            unreadableResponse = false
            lastUpdated = date
            status = .ok
            failures = 0
            if let end = parsed.snapshot.duet?.endsAt {
                promotionEndsAt = end
                settings.setDate(end, StoreKey.promotionEnd)
            }
            if let history {
                try? history.insert(HistoryRecord(snapshot: parsed.snapshot, date: date))
                if date.timeIntervalSince(lastPrune) > 6 * 3_600 {
                    try? history.prune(now: date)
                    lastPrune = date
                }
                historyVersion += 1
            }
            evaluateAlerts(snapshot: parsed.snapshot, signedOut: false, formatProblem: formatProblem)
            evaluateCoach()
            scheduleNext()
        case .signedOut:
            status = .signedOut
            refreshTimer?.invalidate()
            nextRefreshAt = nil
            evaluateAlerts(snapshot: nil, signedOut: true, formatProblem: false)
        case .challenge:
            fetcher?.reloadPage()
            fail("claude.ai is checking the connection")
        case .unreadable:
            unreadableResponse = true
            evaluateAlerts(snapshot: nil, signedOut: false, formatProblem: true)
            fail("Claude sent something Kwotabar can't read")
        case .failed(let message):
            fail(message)
        }
    }

    private func fail(_ message: String) {
        failures += 1
        status = online ? .failed(message) : .offline
        scheduleNext()
    }

    /// True when Claude's data no longer has what the app expects.
    var formatProblem: Bool {
        if unreadableResponse || issues.contains(.planLimitsMissing) { return true }
        // Most accounts never have Duet credit. Its absence only matters for one that had it, before the promotion ends.
        return issues.contains(.duetMissing) && promotionEndsAt != nil && !promotionOver
    }

    var promotionOver: Bool {
        guard let end = promotionEndsAt else { return false }
        return now >= end
    }

    private func scheduleNext() {
        refreshTimer?.invalidate()
        guard !isPreview, settings.claudeEnabled, status != .signedOut, !asleep, online else { nextRefreshAt = nil; return }
        let interval = Double(settings.refreshMinutes) * 60
        var delay = failures > 0 ? min(30 * 60, 60 * pow(2, Double(failures))) : interval
        // Also refresh just after a limit resets, so the numbers change on time.
        if failures == 0, let s = snapshot {
            let date = Date()
            let resets = [s.duet?.dailyResetsAt, s.duet?.resetsAt, s.fiveHour?.resetsAt, s.sevenDay?.resetsAt].compactMap { $0 }
            if let soonest = resets.map({ $0.timeIntervalSince(date) + 15 }).filter({ $0 > 0 }).min(), soonest < delay {
                delay = soonest
            }
        }
        schedule(after: delay, reason: .timer)
    }

    private func schedule(after seconds: TimeInterval, reason: Reason) {
        guard !isPreview else { return }
        refreshTimer?.invalidate()
        var delay = seconds
        if let last = lastAttemptAt { delay = max(delay, 60 - Date().timeIntervalSince(last) + 0.5) }
        delay = max(delay, 1)
        nextRefreshAt = Date().addingTimeInterval(delay)
        refreshTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.refresh(reason) }
        }
        refreshTimer?.tolerance = min(20, delay * 0.1)
    }

    // MARK: Alerts

    private func evaluateAlerts(snapshot: UsageSnapshot?, signedOut: Bool, formatProblem: Bool) {
        guard !isPreview, settings.claudeEnabled else { return }
        var input = AlertInput(snapshot: snapshot, signedOut: signedOut, formatProblem: formatProblem,
                               promotionEndsAt: promotionEndsAt, now: Date())
        input.planName = MeterKind.planTitle(settings.claudePlan)
        let before = alertState
        let alerts = AlertEngine.evaluate(input, state: &alertState, isEnabled: { [settings] in settings.isEnabled($0) })
        if alertState != before, let data = try? JSONEncoder().encode(alertState) {
            settings.setData(data, StoreKey.alerts)
        }
        alerts.forEach { notifier?.post($0) }
    }

    /// Codex alerts share the saved alert state with Claude's.
    func evaluateCodexAlerts(_ codex: CodexSnapshot?, signedOut: Bool) {
        guard !isPreview else { return }
        let before = alertState
        let alerts = AlertEngine.evaluateCodex(codex, signedOut: signedOut, now: Date(), state: &alertState,
                                               isEnabled: { [settings] in settings.isEnabled($0) })
        if alertState != before, let data = try? JSONEncoder().encode(alertState) {
            settings.setData(data, StoreKey.alerts)
        }
        alerts.forEach { notifier?.post($0) }
        evaluateCoach()
    }

    /// "Make the most of your plan": the reminder before a reset, the early run-out warning and the weekly recap.
    func evaluateCoach() {
        guard !isPreview else { return }
        let date = Date()
        let meters = CoachMeter.from(claude: settings.claudeEnabled ? snapshot : nil, plan: settings.claudePlan,
                                     duetActive: !promotionOver, codex: settings.codexEnabled ? codex?.snapshot : nil)
        let enabled: (AlertID) -> Bool = { [settings] in settings.isEnabled($0) }
        let before = alertState
        var alerts: [Alert] = []
        if let a = Coach.reminder(meters, leftAtLeast: Double(settings.reminderLeftPercent) / 100, now: date,
                                  state: &alertState, isEnabled: enabled) { alerts.append(a) }
        if let a = Coach.paceWarning(meters, now: date, state: &alertState, isEnabled: enabled) { alerts.append(a) }
        // The recap reads the saved history, so only when it's due.
        let cal = Calendar.current
        if cal.component(.weekday, from: date) == settings.recapWeekday, cal.component(.hour, from: date) >= 19,
           !(alertState.lastRecap.map { cal.isDate($0, inSameDayAs: date) } ?? false) {
            let since = date.addingTimeInterval(-8 * 86_400)
            if let a = Coach.recap(weekday: settings.recapWeekday, now: date, plan: settings.claudePlan, duetActive: !promotionOver,
                                   claudeHistory: settings.claudeEnabled ? (history?.records(since: since) ?? []) : [],
                                   codexHistory: settings.codexEnabled ? (history?.codexRecords(since: since) ?? []) : [],
                                   state: &alertState, isEnabled: enabled) { alerts.append(a) }
        }
        if alertState != before, let data = try? JSONEncoder().encode(alertState) {
            settings.setData(data, StoreKey.alerts)
        }
        alerts.forEach { notifier?.post($0) }
    }

    // MARK: Sign in / out

    /// Called by the sign-in window once claude.ai answers as signed in.
    func didSignIn() {
        fetcher?.reloadPage()
        status = .starting
        needsDiscovery = settings.selectedOrganizationID == nil
        refresh(.signIn)
    }

    /// Clears only Kwotabar's own web data (cookies, storage, cache). Browsers are not touched.
    func signOut() async {
        refreshTimer?.invalidate()
        nextRefreshAt = nil
        let store = WKWebsiteDataStore.default()
        await store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
        alertState.signedOutNotified = true // no notification for a sign-out you chose
        if let data = try? JSONEncoder().encode(alertState) { settings.setData(data, StoreKey.alerts) }
        snapshot = nil
        issues = []
        organizations = []
        organizationUsage = [:]
        qualifyingOrganizationIDs = []
        settings.selectedOrganizationID = nil
        lastUpdated = nil
        status = .signedOut
        fetcher?.reloadPage()
    }

    // MARK: History

    func historyRecords(since: Date) -> [HistoryRecord] {
        if isPreview { return previewHistory.filter { $0.date >= since } }
        return history?.records(since: since) ?? []
    }

    var historyCount: Int { isPreview ? previewHistory.count : (history?.count() ?? 0) }

    func clearHistory() {
        if isPreview { previewHistory = [] } else { try? history?.clear() }
        historyVersion += 1
    }
}
