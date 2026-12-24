import Foundation
import KwotabarCore

/// Everything the user can change in Settings, saved in the app's own preferences.
@MainActor
final class AppSettings: ObservableObject {
    static let refreshChoices = [2, 5, 10, 15]
    /// "Remind me before a weekly reset if this much is left".
    static let reminderChoices = [30, 50, 70]

    private enum Key {
        static let refresh = "refreshMinutes"
        static let menuStyle = "menuBarStyle"
        static let menuDuet = "menuShowDuet"
        static let menuPlan = "menuShowMax"   // saved under its first name
        static let menuCodex = "menuShowCodex"
        static let amountStyle = "amountStyle"
        static let meterStyle = "meterStyle"
        static let meterSet = "meterSet"
        static let notch = "notchEnabled"
        static let claude = "claudeEnabled"
        static let codex = "codexEnabled"
        static let disabledAlerts = "disabledAlerts"
        static let org = "selectedOrganization"
        static let plan = "claudePlan"
        static let planDetail = "claudePlanDetail"
        static let welcome = "welcomeCompleted"
        static let reminderLeft = "reminderLeftPercent"
        static let recapDay = "recapWeekday"
        static let updates = "checkForUpdates"
    }

    private let defaults: UserDefaults

    @Published var refreshMinutes: Int { didSet { defaults.set(refreshMinutes, forKey: Key.refresh) } }
    /// Just the K icon in the menu bar, or an icon and number for each service.
    @Published var menuBarStyle: MenuBarStyle { didSet { defaults.set(menuBarStyle.rawValue, forKey: Key.menuStyle) } }
    /// Which numbers the menu bar shows (with "Icons and numbers").
    @Published var menuShowDuet: Bool { didSet { defaults.set(menuShowDuet, forKey: Key.menuDuet) } }
    @Published var menuShowPlan: Bool { didSet { defaults.set(menuShowPlan, forKey: Key.menuPlan) } }
    @Published var menuShowCodex: Bool { didSet { defaults.set(menuShowCodex, forKey: Key.menuCodex) } }
    /// Amounts as "left" (rings and bars empty as you use them) or "used" (they fill up).
    @Published var amountStyle: AmountStyle { didSet { defaults.set(amountStyle.rawValue, forKey: Key.amountStyle) } }
    /// Ring or bar meters in the dropdown and the notch view.
    @Published var meterStyle: MeterStyle { didSet { defaults.set(meterStyle.rawValue, forKey: Key.meterStyle) } }
    /// The main meter for each service, or every limit.
    @Published var meterSet: MeterSet { didSet { defaults.set(meterSet.rawValue, forKey: Key.meterSet) } }
    @Published var notchEnabled: Bool { didSet { defaults.set(notchEnabled, forKey: Key.notch) } }
    /// Which services to watch. At least one stays on (see `setService`).
    @Published private(set) var claudeEnabled: Bool { didSet { defaults.set(claudeEnabled, forKey: Key.claude) } }
    @Published private(set) var codexEnabled: Bool { didSet { defaults.set(codexEnabled, forKey: Key.codex) } }
    @Published var disabledAlerts: Set<AlertID> {
        didSet { defaults.set(disabledAlerts.map(\.rawValue).sorted(), forKey: Key.disabledAlerts) }
    }
    @Published var selectedOrganizationID: String? {
        didSet { defaults.set(selectedOrganizationID, forKey: Key.org) }
    }
    /// The plan of the organization being shown, remembered between launches.
    @Published var claudePlan: ClaudePlan? { didSet { defaults.set(claudePlan?.rawValue, forKey: Key.plan) } }
    /// "Max 20x"
    @Published var claudePlanDetail: String? { didSet { defaults.set(claudePlanDetail, forKey: Key.planDetail) } }
    /// The welcome screen was finished or skipped.
    @Published var welcomeCompleted: Bool { didSet { defaults.set(welcomeCompleted, forKey: Key.welcome) } }
    /// Remind before a weekly reset when at least this many percent are left.
    @Published var reminderLeftPercent: Int { didSet { defaults.set(reminderLeftPercent, forKey: Key.reminderLeft) } }
    /// The weekly recap's day (1 = Sunday … 7 = Saturday), sent from 7 PM.
    @Published var recapWeekday: Int { didSet { defaults.set(recapWeekday, forKey: Key.recapDay) } }
    /// Look for a new version on GitHub once a day.
    @Published var checkForUpdates: Bool { didSet { defaults.set(checkForUpdates, forKey: Key.updates) } }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let r = defaults.integer(forKey: Key.refresh)
        refreshMinutes = AppSettings.refreshChoices.contains(r) ? r : 5
        let menuStyle = MenuBarStyle.starting(saved: defaults.string(forKey: Key.menuStyle),
                                              usedBefore: defaults.bool(forKey: Key.welcome))
        menuBarStyle = menuStyle
        // Saved right away, so a new user's icon doesn't turn into numbers once the welcome screen is done.
        defaults.set(menuStyle.rawValue, forKey: Key.menuStyle)
        menuShowDuet = defaults.object(forKey: Key.menuDuet) as? Bool ?? true
        menuShowPlan = defaults.object(forKey: Key.menuPlan) as? Bool ?? true
        menuShowCodex = defaults.object(forKey: Key.menuCodex) as? Bool ?? true
        amountStyle = defaults.string(forKey: Key.amountStyle).flatMap(AmountStyle.init(rawValue:)) ?? .left
        meterStyle = defaults.string(forKey: Key.meterStyle).flatMap(MeterStyle.init(rawValue:)) ?? .ring
        meterSet = defaults.string(forKey: Key.meterSet).flatMap(MeterSet.init(rawValue:)) ?? .main
        notchEnabled = defaults.object(forKey: Key.notch) as? Bool ?? true
        let claude = defaults.object(forKey: Key.claude) as? Bool ?? true
        let codex = defaults.object(forKey: Key.codex) as? Bool ?? true
        claudeEnabled = claude || !codex
        codexEnabled = codex
        disabledAlerts = Set((defaults.stringArray(forKey: Key.disabledAlerts) ?? []).compactMap(AlertID.init(rawValue:)))
        selectedOrganizationID = defaults.string(forKey: Key.org)
        claudePlan = defaults.string(forKey: Key.plan).flatMap(ClaudePlan.init(rawValue:))
        claudePlanDetail = defaults.string(forKey: Key.planDetail)
        welcomeCompleted = defaults.bool(forKey: Key.welcome)
        let left = defaults.integer(forKey: Key.reminderLeft)
        reminderLeftPercent = AppSettings.reminderChoices.contains(left) ? left : 50
        let day = defaults.integer(forKey: Key.recapDay)
        recapWeekday = (1...7).contains(day) ? day : 1
        checkForUpdates = defaults.object(forKey: Key.updates) as? Bool ?? true
    }

    func isEnabled(_ id: AlertID) -> Bool { !disabledAlerts.contains(id) }

    func setAlert(_ id: AlertID, enabled: Bool) {
        if enabled { disabledAlerts.remove(id) } else { disabledAlerts.insert(id) }
    }

    func isEnabled(_ service: Service) -> Bool { service == .claude ? claudeEnabled : codexEnabled }

    /// Turns a service on or off. Turning off the last one that's on is refused, so the app always shows something.
    @discardableResult
    func setService(_ service: Service, enabled: Bool) -> Bool {
        if !enabled && !isEnabled(service == .claude ? .codex : .claude) { return false }
        if service == .claude { claudeEnabled = enabled } else { codexEnabled = enabled }
        return true
    }

    // Small values the app remembers between launches.
    func data(_ key: String) -> Data? { defaults.data(forKey: key) }
    func setData(_ data: Data?, _ key: String) { defaults.set(data, forKey: key) }
    func date(_ key: String) -> Date? { defaults.object(forKey: key) as? Date }
    func setDate(_ date: Date?, _ key: String) { defaults.set(date, forKey: key) }
}
