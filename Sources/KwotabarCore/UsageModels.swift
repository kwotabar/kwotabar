import Foundation

/// One usage limit window (the 5-hour session or the weekly limit).
public struct LimitWindow: Equatable, Sendable {
    /// Whole percent, as Claude's own page shows it ("utilization").
    public var percent: Double?
    /// More precise percent ("utilization_precise").
    public var precisePercent: Double?
    public var resetsAt: Date?

    public init(percent: Double? = nil, precisePercent: Double? = nil, resetsAt: Date? = nil) {
        self.percent = percent
        self.precisePercent = precisePercent
        self.resetsAt = resetsAt
    }

    /// The percent to show and to alert on (matches claude.ai).
    public var displayPercent: Double? { percent ?? precisePercent.map { $0.rounded() } }
    /// The most precise percent available (used for history charts).
    public var bestPercent: Double? { precisePercent ?? percent }
}

/// A weekly limit that applies to one model or surface, e.g. "Fable".
public struct ScopedLimit: Equatable, Sendable, Identifiable {
    public var name: String
    public var window: LimitWindow
    public var id: String { name }

    public init(name: String, window: LimitWindow) {
        self.name = name
        self.window = window
    }
}

/// What the 24-hour Duet window is doing right now.
public enum DailyWindowStatus: Equatable, Sendable {
    /// The window is running and ends at this time.
    case running(endsAt: Date)
    /// No window yet; it begins at the next Duet use.
    case notStarted
    /// The window's end time has passed; fresh numbers are on the way.
    case resetting
}

/// The Claude Duet promotional credit (internal code name "maple_sundial").
public struct DuetCredit: Equatable, Sendable {
    /// The JSON key it was found under, so a rename can be noticed.
    public var sourceKey: String
    public var limit: Double?
    public var usedRaw: Double?
    public var remainingRaw: Double?
    public var dailyLimit: Double?
    public var dailyRemaining: Double?
    public var dailyResetsAt: Date?
    public var started: Bool?
    public var state: String?
    public var lockedReason: String?
    public var availableAgainAt: Date?
    public var resetsAt: Date?
    public var endsAt: Date?

    public init(sourceKey: String, limit: Double? = nil, usedRaw: Double? = nil, remainingRaw: Double? = nil,
                dailyLimit: Double? = nil, dailyRemaining: Double? = nil, dailyResetsAt: Date? = nil,
                started: Bool? = nil, state: String? = nil, lockedReason: String? = nil,
                availableAgainAt: Date? = nil, resetsAt: Date? = nil, endsAt: Date? = nil) {
        self.sourceKey = sourceKey
        self.limit = limit
        self.usedRaw = usedRaw
        self.remainingRaw = remainingRaw
        self.dailyLimit = dailyLimit
        self.dailyRemaining = dailyRemaining
        self.dailyResetsAt = dailyResetsAt
        self.started = started
        self.state = state
        self.lockedReason = lockedReason
        self.availableAgainAt = availableAgainAt
        self.resetsAt = resetsAt
        self.endsAt = endsAt
    }

    // MARK: Weekly credit

    /// Dollars used this week: used_dollars, or limit − remaining.
    public var weeklyUsed: Double? {
        if let u = usedRaw { return u }
        if let l = limit, let r = remainingRaw { return l - r }
        return nil
    }

    /// Dollars left this week (can be negative if over the limit).
    public var weeklyRemaining: Double? {
        if let r = remainingRaw { return r }
        if let l = limit, let u = usedRaw { return l - u }
        return nil
    }

    /// Dollars left, never below zero (for display).
    public var weeklyLeftForDisplay: Double? { weeklyRemaining.map { max(0, $0) } }

    /// How far over the weekly limit, if at all.
    public var weeklyOverBy: Double? {
        guard let l = limit, let u = weeklyUsed else { return nil }
        let over = u - l
        return over > 0.005 ? over : nil
    }

    /// Fraction of the weekly credit used (0…1, can exceed 1 when over).
    public var weeklyFraction: Double? {
        guard let l = limit, l > 0, let u = weeklyUsed else { return nil }
        return max(0, u / l)
    }

    // MARK: 24-hour limit

    /// Dollars used in the current 24-hour window: daily_limit − daily_remaining.
    /// Deliberately NOT used_dollars: the 24-hour window can start before the weekly reset,
    /// so this can be larger than the weekly figure.
    public var dailyUsed: Double? {
        guard let l = dailyLimit, let r = dailyRemaining else { return nil }
        return max(0, l - r)
    }

    public var dailyLeftForDisplay: Double? { dailyRemaining.map { max(0, $0) } }

    public var dailyFraction: Double? {
        guard let l = dailyLimit, l > 0, let u = dailyUsed else { return nil }
        return u / l
    }

    public func dailyWindow(now: Date) -> DailyWindowStatus {
        guard let end = dailyResetsAt, started != false else { return .notStarted }
        return end > now ? .running(endsAt: end) : .resetting
    }

    /// True when Claude says the credit is usable ("available" or no state given).
    public var isAvailable: Bool {
        guard let s = state?.lowercased() else { return true }
        return s == "available"
    }
}

public struct BreakdownRow: Equatable, Sendable, Identifiable {
    public var key: String
    public var displayName: String
    /// Share of this week's usage (all rows add up to about 100).
    public var percent: Double?
    /// Share of the weekly limit.
    public var percentOfLimit: Double?
    public var id: String { key }

    public init(key: String, displayName: String, percent: Double?, percentOfLimit: Double?) {
        self.key = key
        self.displayName = displayName
        self.percent = percent
        self.percentOfLimit = percentOfLimit
    }
}

public struct WeeklyBreakdown: Equatable, Sendable {
    public var windowStartedAt: Date?
    public var rows: [BreakdownRow]

    public init(windowStartedAt: Date?, rows: [BreakdownRow]) {
        self.windowStartedAt = windowStartedAt
        self.rows = rows
    }
}

public enum BreakdownStatus: Equatable, Sendable {
    /// Rows for the current week.
    case current(WeeklyBreakdown)
    /// Rows that belong to an earlier week (Claude still sends last week's rows just after a reset).
    case previousWeek(WeeklyBreakdown)
    /// Missing or no rows.
    case empty
}

/// Claude's own thresholds for turning the meter amber/red.
public struct Meter: Equatable, Sendable {
    public var showFrom: Double
    public var warning: Double
    public var critical: Double

    public init(showFrom: Double = 70, warning: Double = 75, critical: Double = 90) {
        self.showFrom = showFrom
        self.warning = warning
        self.critical = critical
    }

    public enum Level: Equatable, Sendable { case normal, warning, critical }

    public func level(forPercentUsed p: Double?) -> Level {
        guard let p else { return .normal }
        if p >= critical { return .critical }
        if p >= warning { return .warning }
        return .normal
    }
}

/// Whether usage credits (paid extra usage) are turned on.
public enum CreditsStatus: Equatable, Sendable {
    case off, on, unknown
}

/// Everything Kwotabar shows, parsed from one /usage response.
public struct UsageSnapshot: Equatable, Sendable {
    public var fiveHour: LimitWindow?
    public var sevenDay: LimitWindow?
    public var scoped: [ScopedLimit]
    public var duet: DuetCredit?
    public var breakdown: WeeklyBreakdown?
    public var extraUsageEnabled: Bool?
    public var spendEnabled: Bool?
    public var meter: Meter

    public init(fiveHour: LimitWindow? = nil, sevenDay: LimitWindow? = nil, scoped: [ScopedLimit] = [],
                duet: DuetCredit? = nil, breakdown: WeeklyBreakdown? = nil,
                extraUsageEnabled: Bool? = nil, spendEnabled: Bool? = nil, meter: Meter = Meter()) {
        self.fiveHour = fiveHour
        self.sevenDay = sevenDay
        self.scoped = scoped
        self.duet = duet
        self.breakdown = breakdown
        self.extraUsageEnabled = extraUsageEnabled
        self.spendEnabled = spendEnabled
        self.meter = meter
    }

    /// Has the Max plan limits (5-hour and/or weekly).
    public var hasPlanLimits: Bool { fiveHour != nil || sevenDay != nil }

    /// On if either flag says money could be charged; off only when a flag says off and none says on.
    public var creditsStatus: CreditsStatus {
        if extraUsageEnabled == true || spendEnabled == true { return .on }
        if extraUsageEnabled == false || spendEnabled == false { return .off }
        return .unknown
    }

    /// Start of the current weekly window, from the weekly reset time.
    public var currentWeekStart: Date? {
        if let r = sevenDay?.resetsAt { return r.addingTimeInterval(-7 * 86_400) }
        if let r = duet?.resetsAt { return r.addingTimeInterval(-7 * 86_400) }
        return nil
    }

    public var breakdownStatus: BreakdownStatus {
        guard let b = breakdown, !b.rows.isEmpty else { return .empty }
        if let started = b.windowStartedAt, let weekStart = currentWeekStart,
           started < weekStart.addingTimeInterval(-3_600) {
            return .previousWeek(b)
        }
        return .current(b)
    }

    /// Fable (or other model-specific) weekly limit, if any.
    public var primaryScoped: ScopedLimit? { scoped.first }
}
