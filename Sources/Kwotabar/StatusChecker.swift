import Combine
import Foundation
import KwotabarCore

/// Anthropic's and OpenAI's public status pages, checked every 10 minutes while "Tell me when Claude or
/// OpenAI report an outage" is on. Plain GET requests with no cookies: nothing about you is sent.
@MainActor
final class StatusChecker: ObservableObject {
    /// What a status page says: the overall status, the problems still open, and what's affected.
    typealias Report = StatusSummary

    struct Page {
        let api: URL
        let page: URL
        /// "Claude", "OpenAI"
        let company: String
    }

    static let pages: [Service: Page] = [
        .claude: Page(api: URL(string: "https://status.claude.com/api/v2/summary.json")!,
                      page: URL(string: "https://status.claude.com")!, company: "Claude"),
        .codex: Page(api: URL(string: "https://status.openai.com/api/v2/summary.json")!,
                     page: URL(string: "https://status.openai.com")!, company: "OpenAI"),
    ]

    @Published private(set) var reports: [Service: Report] = [:]

    private let settings: AppSettings
    var notifier: Notifier?
    private var timer: Timer?
    private var lastCheck: Date?
    private var notified: [Service: String] = [:]
    private var cancellables = Set<AnyCancellable>()
    private let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.httpCookieStorage = nil
        c.httpShouldSetCookies = false
        c.urlCache = nil
        c.timeoutIntervalForRequest = 15
        return URLSession(configuration: c)
    }()

    init(settings: AppSettings) {
        self.settings = settings
    }

    var isOn: Bool { settings.isEnabled(.outage) }

    func start() {
        settings.$disabledAlerts.map { !$0.contains(.outage) }.removeDuplicates().dropFirst().sink { [weak self] on in
            DispatchQueue.main.async { on ? self?.check() : self?.stop() }
        }.store(in: &cancellables)
        settings.$claudeEnabled.combineLatest(settings.$codexEnabled).dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { self?.check() }
        }.store(in: &cancellables)
        timer = Timer.scheduledTimer(withTimeInterval: 10 * 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.check() }
        }
        timer?.tolerance = 60
        check()
    }

    private func stop() {
        reports = [:]
        notified = [:]
    }

    /// When the dropdown opens: check again if the last check is over 2 minutes old.
    func checkIfStale() {
        if let last = lastCheck, Date().timeIntervalSince(last) < 120 { return }
        check()
    }

    func check() {
        guard isOn else { stop(); return }
        lastCheck = Date()
        for service in [Service.claude, .codex] {
            guard settings.isEnabled(service), let page = Self.pages[service] else {
                reports[service] = nil
                continue
            }
            Task { await fetch(service, page) }
        }
    }

    private func fetch(_ service: Service, _ page: Page) async {
        var request = URLRequest(url: page.api)
        request.httpMethod = "GET"
        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let report = StatusSummaryParser.parse(data) else { return }
        guard isOn, settings.isEnabled(service) else { return }
        reports[service] = report
        if report.isOutage {
            if notified[service] != report.indicator {
                notified[service] = report.indicator
                notifier?.post(Alert(id: .outage, title: "\(page.company) is having problems",
                                     body: "\(page.company)'s status page says: \(report.description)."))
            }
        } else {
            notified[service] = nil
        }
    }

    /// For the preview pictures.
    func setPreview(_ reports: [Service: Report]) { self.reports = reports }
}
