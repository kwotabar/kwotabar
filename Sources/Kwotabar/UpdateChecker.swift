import Combine
import Foundation
import KwotabarCore

/// Looks on GitHub for a newer version of Kwotabar, once a day while "Check for updates" is on, or when
/// asked. It only reads the public release list; it never downloads or installs anything by itself.
@MainActor
final class UpdateChecker: ObservableObject {
    enum State: Equatable {
        case idle
        case checking
        case upToDate
        case available(version: String, page: URL)
        case noReleases
        case failed
    }

    static let repository = "kwotabar/kwotabar"
    static let projectPage = URL(string: "https://github.com/kwotabar/kwotabar")!
    static let releasesPage = URL(string: "https://github.com/kwotabar/kwotabar/releases")!
    static let newIssuePage = URL(string: "https://github.com/kwotabar/kwotabar/issues/new")!
    static let privacyPage = URL(string: "https://github.com/kwotabar/kwotabar#privacy")!

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
    }
    static var currentBuild: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var lastChecked: Date?

    private let settings: AppSettings
    private var timer: Timer?
    private var cancellables = Set<AnyCancellable>()
    private static let lastCheckKey = "lastUpdateCheck"

    init(settings: AppSettings) {
        self.settings = settings
        lastChecked = settings.date(Self.lastCheckKey)
    }

    var updateAvailable: (version: String, page: URL)? {
        if case .available(let v, let p) = state { return (v, p) }
        return nil
    }

    func start() {
        timer = Timer.scheduledTimer(withTimeInterval: 3_600, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.checkIfDue() }
        }
        timer?.tolerance = 300
        settings.$checkForUpdates.dropFirst().removeDuplicates().sink { [weak self] on in
            DispatchQueue.main.async { if on { self?.check() } }
        }.store(in: &cancellables)
        // A little after launch, so it doesn't compete with the first refresh.
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in self?.checkIfDue() }
    }

    private func checkIfDue() {
        guard settings.checkForUpdates else { return }
        if let last = lastChecked, Date().timeIntervalSince(last) < 86_400, state != .idle { return }
        check()
    }

    func check() {
        guard state != .checking else { return }
        state = .checking
        Task {
            var request = URLRequest(url: URL(string: "https://api.github.com/repos/\(Self.repository)/releases/latest")!)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            request.setValue("Kwotabar/\(Self.currentVersion)", forHTTPHeaderField: "User-Agent")
            let config = URLSessionConfiguration.ephemeral
            config.httpShouldSetCookies = false
            config.timeoutIntervalForRequest = 20
            let session = URLSession(configuration: config)
            let result = try? await session.data(for: request)
            let date = Date()
            lastChecked = date
            settings.setDate(date, Self.lastCheckKey)
            guard let (data, response) = result, let http = response as? HTTPURLResponse else { state = .failed; return }
            if http.statusCode == 404 { state = .noReleases; return }
            guard http.statusCode == 200, let o = JSON.object(from: data), let tag = o["tag_name"] as? String else {
                state = .failed
                return
            }
            let page = (o["html_url"] as? String).flatMap(URL.init(string:)) ?? Self.releasesPage
            state = AppVersion.isNewer(tag, than: Self.currentVersion)
                ? .available(version: AppVersion.clean(tag), page: page) : .upToDate
            log.notice("update check: \(String(describing: self.state), privacy: .public)")
        }
    }
}
