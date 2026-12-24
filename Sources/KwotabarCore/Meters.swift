import Foundation

// What the menu bar, the dropdown and the notch panel show: one meter each for Claude Duet (when the
// account has promotional credit), the Claude plan and Codex (or every limit), plus short lines under them.

/// How much room Kwotabar takes in the menu bar.
public enum MenuBarStyle: String, CaseIterable, Identifiable, Sendable {
    case icon, numbers
    public var id: String { rawValue }
    public var title: String { self == .icon ? "Icon only" : "Icons and numbers" }

    /// What to start with. Someone who used Kwotabar before there was a choice keeps their numbers;
    /// someone new starts with the icon (and can pick on the welcome screen).
    public static func starting(saved: String?, usedBefore: Bool) -> MenuBarStyle {
        saved.flatMap(MenuBarStyle.init(rawValue:)) ?? (usedBefore ? .numbers : .icon)
    }
}

/// Ring or bar meters, chosen in Settings.
public enum MeterStyle: String, CaseIterable, Codable, Sendable, Identifiable {
    case ring, bar
    public var id: String { rawValue }
    public var title: String { self == .ring ? "Ring" : "Bar" }
}

/// Just the main meter for each, or every limit.
public enum MeterSet: String, CaseIterable, Codable, Sendable, Identifiable {
    case main, all
    public var id: String { rawValue }
    public var title: String { self == .main ? "Main" : "All limits" }
}

public enum Service: String, Sendable { case claude, codex }

/// The things Kwotabar watches: Claude promotional credit (Duet), the Claude plan's limits, Codex.
public enum MeterKind: String, CaseIterable, Sendable, Identifiable {
    case duet, plan, codex

    public var id: String { rawValue }
    public var service: Service { self == .codex ? .codex : .claude }

    /// The title when the plan isn't known: "Claude Duet", "Claude plan", "Codex"
    public var title: String {
        switch self {
        case .duet: return "Claude Duet"
        case .plan: return "Claude plan"
        case .codex: return "Codex"
        }
    }

    /// "Duet", "Plan", "Codex"
    public var shortName: String {
        switch self {
        case .duet: return "Duet"
        case .plan: return "Plan"
        case .codex: return "Codex"
        }
    }

    /// "Claude Max plan" for a known plan.
    public static func planTitle(_ plan: ClaudePlan?) -> String { plan.map { "Claude \($0.name) plan" } ?? "Claude plan" }
}

public struct MeterItem: Equatable, Sendable, Identifiable {
    public var id: String
    /// "Duet", "24-hour", "Weekly", "5-hour"
    public var title: String
    /// "$1.54", "1%"
    public var value: String
    /// "used of $500", "left of weekly"
    public var detail: String
    /// How full the ring or bar is (0…1), following the left/used choice.
    public var fill: Double
    public var level: Meter.Level
    /// "Resets Sun 6:00 AM", "Ends in 3h 12m", "Not started"
    public var note: String?
    /// Will it last until it resets? nil when the window isn't known.
    public var pace: Pace? = nil
    /// "On track. Plenty left for the week."
    public var paceText: String? = nil
    /// Where the even-pace mark goes on the meter (same scale as `fill`).
    public var marker: Double? = nil

    /// "used" or "left".
    public var word: String { String(detail.prefix { $0 != " " }) }
}

/// A short line under a meter: information (normal level), or a warning when a limit gets close.
public struct MeterLine: Equatable, Sendable {
    public var text: String
    public var level: Meter.Level
    /// A small bar can be drawn next to an information line.
    public var fill: Double?

    public init(text: String, level: Meter.Level, fill: Double? = nil) {
        self.text = text
        self.level = level
        self.fill = fill
    }
}

public struct MeterGroup: Equatable, Sendable {
    public var kind: MeterKind
    public var items: [MeterItem]
    public var lines: [MeterLine]
    /// "Claude Max plan"
    public var title: String
    /// What sits in the middle of the ring: "$", "Max", "Pro". Codex shows its logo instead.
    public var center: String

    public init(kind: MeterKind, items: [MeterItem], lines: [MeterLine], title: String? = nil, center: String? = nil) {
        self.kind = kind
        self.items = items
        self.lines = lines
        self.title = title ?? kind.title
        self.center = center ?? (kind == .duet ? "$" : kind.shortName)
    }

    public var service: Service { kind.service }
    public var warnings: [MeterLine] { lines.filter { $0.level != .normal } }

    /// The highest warning level among the meters and lines.
    public var level: Meter.Level {
        let all = items.map(\.level) + lines.map(\.level)
        if all.contains(.critical) { return .critical }
        if all.contains(.warning) { return .warning }
        return .normal
    }
}

public enum Meters {
    // MARK: Claude Duet

    /// The Duet credit, or nil when there is none (for example after the promotion ends).
    public static func duet(_ s: UsageSnapshot, set: MeterSet, style: AmountStyle, now: Date) -> MeterGroup? {
        guard let d = s.duet else { return nil }
        let meter = s.meter
        var weekly: MeterItem?
        var daily: MeterItem?
        if let amount = d.weeklyAmount(style), let limit = d.limit, let f = d.weeklyFraction, let fill = d.weeklyFill(style) {
            weekly = withPace(MeterItem(id: "duet", title: "Duet", value: Fmt.money(amount),
                               detail: "\(style.word) of \(Fmt.limit(limit))", fill: fill,
                               level: meter.level(forPercentUsed: f * 100),
                               note: d.resetsAt.map { "Resets \(Fmt.weekdayTime($0))" }),
                              used: f, resetsAt: d.resetsAt, length: 7 * 86_400, style: style, now: now)
        }
        if let amount = d.dailyAmount(style), let limit = d.dailyLimit, let f = d.dailyFraction, let fill = d.dailyFill(style) {
            var running: Date?
            if case .running(let end) = d.dailyWindow(now: now) { running = end }
            daily = withPace(MeterItem(id: "daily", title: "24-hour", value: Fmt.money(amount),
                              detail: "\(style.word) of \(Fmt.limit(limit))", fill: fill,
                              level: meter.level(forPercentUsed: f * 100), note: dailyNote(d, now: now)),
                             used: f, resetsAt: running, length: 86_400, style: style, now: now)
        }
        var items: [MeterItem]
        var lines: [MeterLine] = []
        switch set {
        case .all:
            items = [weekly, daily].compactMap { $0 }
        case .main:
            items = [weekly ?? daily].compactMap { $0 }
            if weekly != nil, let daily, daily.level != .normal {
                lines.append(MeterLine(text: warningText(daily), level: daily.level))
            }
        }
        if !d.isAvailable {
            lines.append(MeterLine(text: "Duet credit is unavailable right now", level: .critical))
        }
        return items.isEmpty && lines.isEmpty ? nil : MeterGroup(kind: .duet, items: items, lines: lines)
    }

    static func dailyNote(_ d: DuetCredit, now: Date) -> String {
        switch d.dailyWindow(now: now) {
        case .running(let end): return "Ends \(Fmt.countdown(to: end, now: now))"
        case .notStarted: return "Not started"
        case .resetting: return "Resetting"
        }
    }

    // MARK: Claude plan

    /// The plan's weekly limit, with its 5-hour session, or nil when Claude sent neither.
    public static func plan(_ s: UsageSnapshot, plan: ClaudePlan? = nil, set: MeterSet, style: AmountStyle, now: Date) -> MeterGroup? {
        let meter = s.meter
        let weekly = s.sevenDay.flatMap {
            percentItem(id: "weekly", title: "Weekly", window: $0, length: 7 * 86_400, meter: meter, style: style, now: now,
                        note: $0.resetsAt.map { "Resets \(Fmt.weekdayTime($0))" })
        }
        let five = s.fiveHour.flatMap {
            percentItem(id: "fiveHour", title: "5-hour", window: $0, length: 5 * 3_600, meter: meter, style: style, now: now,
                        note: $0.resetsAt.map { "Resets \(Fmt.countdown(to: $0, now: now))" })
        }
        let scoped = s.scoped.compactMap { limit in
            percentItem(id: "scoped-\(limit.name)", title: "\(limit.name) weekly", window: limit.window, length: 7 * 86_400,
                        meter: meter, style: style, now: now, note: limit.window.resetsAt.map { "Resets \(Fmt.weekdayTime($0))" })
        }

        var items: [MeterItem]
        var lines: [MeterLine] = []
        switch set {
        case .all:
            items = [weekly, five].compactMap { $0 } + scoped
        case .main:
            items = [weekly ?? five].compactMap { $0 }
            // The 5-hour session is always shown on its own line under the weekly meter.
            if weekly != nil, let five {
                var text = "5-hour session: \(five.value) \(five.word)"
                var level = five.level
                if case .runsOut(let end)? = five.pace?.status, let reset = s.fiveHour?.resetsAt {
                    text += ". At this rate it runs out \(Fmt.approximately(end, now: now)) (resets \(Fmt.countdown(to: reset, now: now)))"
                    if level == .normal { level = .warning }
                } else if let note = five.note {
                    text += ", " + lowerFirst(note)
                }
                lines.append(MeterLine(text: text, level: level, fill: five.fill))
            }
            for item in scoped where item.level != .normal {
                lines.append(MeterLine(text: warningText(item), level: item.level))
            }
        }
        if s.creditsStatus == .on {
            lines.append(MeterLine(text: "Usage credits are on: Claude can charge you for extra usage", level: .critical))
        }
        return items.isEmpty && lines.isEmpty ? nil
            : MeterGroup(kind: .plan, items: items, lines: lines, title: MeterKind.planTitle(plan), center: plan?.name ?? "Plan")
    }

    static func percentItem(id: String, title: String, window: LimitWindow, length: TimeInterval, meter: Meter,
                            style: AmountStyle, now: Date, note: String?) -> MeterItem? {
        guard let used = window.displayPercent.map({ min(100, Swift.max(0, $0)) }) else { return nil }
        let shown = style == .left ? 100 - used : used
        let item = MeterItem(id: id, title: title, value: Fmt.percent(shown), detail: "\(style.word) of \(title.lowercased())",
                             fill: DuetCredit.fill(usedFraction: used / 100, style),
                             level: meter.level(forPercentUsed: used), note: note)
        return withPace(item, used: (window.bestPercent ?? used) / 100, resetsAt: window.resetsAt, length: length, style: style, now: now)
    }

    /// Adds the pace (will it last until the reset?) to a meter.
    static func withPace(_ item: MeterItem, used: Double, resetsAt: Date?, length: TimeInterval, style: AmountStyle, now: Date) -> MeterItem {
        var item = item
        if let pace = Pace.evaluate(usedFraction: used, resetsAt: resetsAt, windowLength: length, now: now) {
            item.pace = pace
            item.paceText = pace.text(now: now)
            item.marker = pace.marker(style)
        }
        return item
    }

    static func warningText(_ item: MeterItem) -> String {
        let detail = item.detail.replacingOccurrences(of: " of \(item.title.lowercased())", with: "")
        var text = "\(item.title): \(item.value) \(detail)"
        if let note = item.note, note != "Not started" { text += ", " + lowerFirst(note) }
        return text
    }

    static func lowerFirst(_ s: String) -> String { s.prefix(1).lowercased() + s.dropFirst() }

    // MARK: Codex

    public static func codex(_ c: CodexSnapshot, set: MeterSet, style: AmountStyle, now: Date) -> MeterGroup {
        let meter = Meter()
        let all = c.windows.map { w -> MeterItem in
            let note: String? = w.resetsAt.map {
                w.kind == .fiveHour ? "Resets \(Fmt.countdown(to: $0, now: now))" : "Resets \(Fmt.weekdayTime($0))"
            }
            let item = MeterItem(id: "codex-\(w.name)", title: w.name, value: Fmt.percent(w.percent(style)),
                                 detail: "\(style.word) of \(w.name.lowercased())", fill: w.fill(style),
                                 level: meter.level(forPercentUsed: w.used), note: note)
            let length: TimeInterval = w.durationMinutes.map { Double($0) * 60 }
                ?? (w.kind == .fiveHour ? 5 * 3_600 : w.kind == .weekly ? 7 * 86_400 : 0)
            return withPace(item, used: w.used / 100, resetsAt: w.resetsAt, length: length, style: style, now: now)
        }
        let items = set == .all ? all : Array(all.prefix(1))
        var lines: [MeterLine] = []
        if set == .main {
            for item in all.dropFirst() where item.level != .normal {
                lines.append(MeterLine(text: warningText(item), level: item.level))
            }
        }
        for limit in c.others {
            for w in limit.windows where meter.level(forPercentUsed: w.used) != .normal {
                lines.append(MeterLine(text: "\(limit.displayName), \(w.name.lowercased()): \(Fmt.percent(w.used)) used",
                                       level: meter.level(forPercentUsed: w.used)))
            }
        }
        if c.limitReached {
            lines.append(MeterLine(text: "Codex usage limit reached", level: .critical))
        } else if c.usageAllowed == false {
            lines.append(MeterLine(text: "Codex use isn't available right now", level: .critical))
        }
        return MeterGroup(kind: .codex, items: items, lines: lines)
    }
}
