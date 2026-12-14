import AppKit
import Combine
import Network
import KwotabarCore

/// Keeps the Codex numbers fresh, on the same schedule and rules as Claude's:
/// at most once a minute, paused while the Mac sleeps or is offline, slower after errors.
@MainActor
final class CodexController: ObservableObject {
    enum Status: Equatable {
        case off
        case starting
        case ok
        case notInstalled
        /// Codex is installed, but only a copy made for the other kind of Mac chip.
        case cantRun
        case signedOut
        case offline
        case failed(String)
    }

    @Published private(set) var snapshot: CodexSnapshot?
    @Published private(set) var status: Status = .starting
    @Published private(set) var lastUpdated: Date?
    @Published private(set) var isRefreshing = false
    @Published private(set) var unreadable = false
    @Published private(set) var nextRefreshAt: Date?
    @Published private(set) var now = Date()
    @Published private(set) var historyVersion = 0
    /// Where Codex was last found. Settings and the welcome window show this, so they always agree.
    @Published private(set) var search: CodexSearch = .missing

    private let settings: AppSettings
    private let isPreview: Bool
    private weak var usage: UsageController?
    private var history: HistoryStore?
    private var previewHistory: [CodexHistoryRecord] = []
    private var timer: Timer?
    private var lastAttemptAt: Date?
    private var failures = 0
    private var asleep = false
    private var online = true
    private var pathMonitor: NWPathMonitor?
    private var observers: [NSObjectProtocol] = []
    private var installWatcher: FolderWatcher?
    private var launchObserver: NSObjectProtocol?
    private var lookTimer: Timer?
    private var cancellables = Set<AnyCancellable>()

    init(settings: AppSettings, usage: UsageController) {
        self.settings = settings
        self.usage = usage
        self.isPreview = false
        history = try? HistoryStore(url: UsageController.supportDirectory.appendingPathComponent("history.sqlite"))
        usage.$now.sink { [weak self] in self?.now = $0 }.store(in: &cancellables)
    }

    /// A fixed, offline controller used to draw preview pictures.
    init(preview snapshot: CodexSnapshot?, status: Status, now: Date, history: [CodexHistoryRecord], settings: AppSettings) {
        self.settings = settings
        self.isPreview = true
        self.snapshot = snapshot
        self.status = status
        self.now = now
        self.lastUpdated = snapshot == nil ? nil : now.addingTimeInterval(-90)
        self.previewHistory = history
        if snapshot != nil { self.search = .found(CodexLocator.candidates(home: NSHomeDirectory())[0]) }
    }

    /// Whether the Codex ring and sections should appear.
    var isShown: Bool { settings.codexEnabled && ![.notInstalled, .cantRun, .off].contains(status) }

    func start() {
        guard !isPreview else { return }
        watchSleepAndNetwork()
        settings.$codexEnabled.removeDuplicates().sink { [weak self] on in
            DispatchQueue.main.async { self?.enabledChanged(on) }
        }.store(in: &cancellables)
        settings.$refreshMinutes.dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { self?.scheduleNext() }
        }.store(in: &cancellables)
    }

    private func enabledChanged(_ on: Bool) {
        if on {
            if status == .off { status = .starting }
            refresh(.settings)
        } else {
            timer?.invalidate()
            nextRefreshAt = nil
            stopWatchingInstallFolders()
            status = .off
        }
    }

    private func watchSleepAndNetwork() {
        let nc = NSWorkspace.shared.notificationCenter
        observers.append(nc.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.asleep = true
                self?.timer?.invalidate()
                self?.nextRefreshAt = nil
            }
        })
        observers.append(nc.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.asleep = false
                self?.schedule(after: 25)
            }
        })
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let isOnline = path.status == .satisfied
            DispatchQueue.main.async { self?.setOnline(isOnline) }
        }
        monitor.start(queue: DispatchQueue(label: "Kwotabar.codex.network"))
        pathMonitor = monitor
    }

    private func setOnline(_ value: Bool) {
        guard value != online else { return }
        online = value
        if value {
            if status == .offline { status = snapshot == nil ? .starting : .ok }
            schedule(after: 5)
        } else {
            timer?.invalidate()
            nextRefreshAt = nil
            if settings.codexEnabled, status != .notInstalled, status != .cantRun { status = .offline }
        }
    }

    // MARK: Refreshing

    func refresh(_ reason: UsageController.Reason) {
        guard !isPreview, settings.codexEnabled, !isRefreshing, !asleep else { return }
        let date = Date()
        if reason == .popover, let u = lastUpdated, date.timeIntervalSince(u) < 60 { return }
        guard online else { status = .offline; return }
        if let last = lastAttemptAt, date.timeIntervalSince(last) < 60 {
            if reason == .manual || reason == .settings {
                schedule(after: 60 - date.timeIntervalSince(last) + 1)
            }
            return
        }
        let found = lookForCodex()
        guard let codex = found.program else {
            status = found == .missing ? .notInstalled : .cantRun
            snapshot = nil
            scheduleNext()
            return
        }
        isRefreshing = true
        lastAttemptAt = date
        Task {
            let outcome = await CodexFetcher.fetch(executable: codex)
            isRefreshing = false
            apply(outcome)
        }
    }

    // MARK: Finding Codex

    /// Looks for Codex and remembers where. Cheap: a few file checks. While Codex is on, macOS
    /// tells Kwotabar when the folders where Codex gets installed change, so it notices
    /// straight away when Codex is installed or removed.
    @discardableResult
    private func lookForCodex() -> CodexSearch {
        let result = CodexLocator.search(apps: Self.openAIApps())
        if result != search { search = result }
        if settings.codexEnabled { watchInstallFolders() } else { stopWatchingInstallFolders() }
        return result
    }

    /// Looks again now: when the dropdown, Settings or the welcome window opens, and after
    /// something changes in the install folders.
    func lookAgain() {
        guard !isPreview, settings.codexEnabled else { return }
        let result = lookForCodex()
        switch (result, status) {
        case (.found, .notInstalled), (.found, .cantRun):
            log.notice("codex found")
            status = .starting
            refresh(.settings)
        case (.cantRun, _) where status != .cantRun:
            log.notice("codex found, but made for the other kind of chip")
            status = .cantRun
            snapshot = nil
        case (.missing, _) where status != .notInstalled:
            log.notice("codex not found")
            status = .notInstalled
            snapshot = nil
        default:
            break
        }
    }

    /// The ChatGPT and Codex apps wherever macOS knows they're installed, found by their app IDs.
    private static func openAIApps() -> [String] {
        CodexLocator.appIDs.flatMap { NSWorkspace.shared.urlsForApplications(withBundleIdentifier: $0) }.map(\.path)
    }

    /// "ChatGPT app", "Codex app", "Codex tool (/opt/homebrew/bin)", "Not found"
    var foundIn: String {
        guard let path = search.path else { return "Not found" }
        if path.contains("/ChatGPT.app/") { return "ChatGPT app" }
        if path.contains("/Codex.app/") { return "Codex app" }
        if path.contains(".app/") { return "an OpenAI app" }
        let folder = (path as NSString).deletingLastPathComponent.replacingOccurrences(of: NSHomeDirectory(), with: "~")
        return "Codex tool (\(folder))"
    }

    /// Why the Codex that was found can't run here, for the Codex card, Settings and the welcome window.
    static let cantRunMessage = CodexChip.macHasAppleChip
        ? "The Codex on this Mac isn't made for this Mac's chip. Install the ChatGPT app or the Codex tool again, and Kwotabar will pick it up."
        : "The Codex on this Mac is made for Macs with Apple chips, and this Mac has an Intel chip. Install the Intel version of the ChatGPT app or the Codex tool, and Kwotabar will pick it up."

    private func watchInstallFolders() {
        guard !isPreview, installWatcher == nil else { return }
        let watcher = FolderWatcher(paths: CodexLocator.watchFolders()) { [weak self] in
            Task { @MainActor in self?.lookSoon() }
        }
        watcher.start()
        installWatcher = watcher
        launchObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.lookSoon() }
        }
        log.notice("watching the Codex install folders")
    }

    private func stopWatchingInstallFolders() {
        guard installWatcher != nil else { return }
        installWatcher?.stop()
        installWatcher = nil
        if let launchObserver { NSWorkspace.shared.notificationCenter.removeObserver(launchObserver) }
        launchObserver = nil
        lookTimer?.invalidate()
        lookTimer = nil
    }

    /// Looks once things have been quiet for 3 seconds, since copying an app takes a moment.
    private func lookSoon() {
        lookTimer?.invalidate()
        lookTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.lookAgain() }
        }
    }

    private func apply(_ outcome: CodexOutcome) {
        let date = Date()
        now = date
        switch outcome {
        case .ok(let s):
            log.notice("codex refresh ok")
            snapshot = s
            unreadable = false
            lastUpdated = date
            status = .ok
            failures = 0
            if let history {
                try? history.insertCodex(CodexHistoryRecord(codex: s, date: date))
                historyVersion += 1
            }
            evaluateAlerts(s, signedOut: false)
        case .signedOut:
            log.notice("codex refresh: signed out")
            status = .signedOut
            snapshot = nil
            failures = 0
            evaluateAlerts(nil, signedOut: true)
        case .unreadable:
            log.notice("codex refresh: unreadable answer")
            unreadable = true
            failures += 1
            status = .failed("Codex sent something Kwotabar can't read")
        case .failed(let message):
            log.notice("codex refresh failed: \(message, privacy: .public)")
            failures += 1
            status = online ? .failed(message) : .offline
        }
        scheduleNext()
    }

    private func scheduleNext() {
        timer?.invalidate()
        guard !isPreview, settings.codexEnabled, !asleep, online else { nextRefreshAt = nil; return }
        let interval = Double(settings.refreshMinutes) * 60
        var delay: TimeInterval
        switch status {
        case .notInstalled, .cantRun: delay = 30 * 60
        default: delay = failures > 0 ? min(30 * 60, 60 * pow(2, Double(failures))) : interval
        }
        // Refresh just after a limit resets, so the numbers change on time.
        if failures == 0, let s = snapshot {
            let resets = s.windows.compactMap(\.resetsAt).map { $0.timeIntervalSinceNow + 15 }.filter { $0 > 0 }
            if let soonest = resets.min(), soonest < delay { delay = soonest }
        }
        schedule(after: delay)
    }

    private func schedule(after seconds: TimeInterval) {
        guard !isPreview else { return }
        timer?.invalidate()
        var delay = seconds
        if let last = lastAttemptAt { delay = max(delay, 60 - Date().timeIntervalSince(last) + 0.5) }
        delay = max(delay, 1)
        nextRefreshAt = Date().addingTimeInterval(delay)
        timer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.refresh(.timer) }
        }
        timer?.tolerance = min(20, delay * 0.1)
    }

    var canRefreshNow: Bool {
        guard let last = lastAttemptAt else { return true }
        return Date().timeIntervalSince(last) >= 60
    }

    // MARK: Alerts

    private func evaluateAlerts(_ s: CodexSnapshot?, signedOut: Bool) {
        usage?.evaluateCodexAlerts(s, signedOut: signedOut)
    }

    // MARK: History

    func historyRecords(since: Date) -> [CodexHistoryRecord] {
        if isPreview { return previewHistory.filter { $0.date >= since } }
        return history?.codexRecords(since: since) ?? []
    }
}
