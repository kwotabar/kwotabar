import Foundation

// "Make the most of your plan": a reminder before a weekly reset when lots is left, a warning when the
// current pace would run out early, and a short weekly recap. Worked out from the numbers on this Mac.

/// One weekly limit the coach looks at.
public struct CoachMeter: Equatable, Sendable {
    /// "planWeekly", "duetWeekly", "codexWeekly"
    public var key: String
    /// "your Claude Max weekly limit", "your Duet credit"
    public var name: String
    public var usedFraction: Double
    public var resetsAt: Date
    /// "58%" or "$310"
    public var leftText: String
    public var leftFraction: Double { max(0, 1 - usedFraction) }

    public init(key: String, name: String, usedFraction: Double, resetsAt: Date, leftText: String) {
        self.key = key
        self.name = name
        self.usedFraction = usedFraction
        self.resetsAt = resetsAt
        self.leftText = leftText
    }

    /// The weekly limits in the current numbers.
    public static func from(claude: UsageSnapshot?, plan: ClaudePlan?, duetActive: Bool, codex: CodexSnapshot?) -> [CoachMeter] {
        var out: [CoachMeter] = []
        if let s = claude {
            if let w = s.sevenDay, let p = w.bestPercent, let r = w.resetsAt {
                let planName = plan.map { "Claude \($0.name)" } ?? "Claude plan's"
                out.append(CoachMeter(key: "planWeekly", name: "your \(planName) weekly limit", usedFraction: p / 100,
                                      resetsAt: r, leftText: Fmt.percent(100 - p)))
            }
            if duetActive, let d = s.duet, let f = d.weeklyFraction, let r = d.resetsAt, let left = d.weeklyLeftForDisplay {
                out.append(CoachMeter(key: "duetWeekly", name: "your Duet credit", usedFraction: f, resetsAt: r,
                                      leftText: Fmt.money(left)))
            }
        }
        if let w = codex?.weekly, let r = w.resetsAt {
            out.append(CoachMeter(key: "codexWeekly", name: "your Codex weekly limit", usedFraction: w.used / 100,
                                  resetsAt: r, leftText: Fmt.percent(100 - w.used)))
        }
        return out
    }
}

public enum Coach {
    /// The reminder goes out between 18 and 2 hours before a reset, in the daytime (8 AM to 9 PM).
    public static let remindWithin: ClosedRange<TimeInterval> = 2 * 3_600 ... 18 * 3_600

    /// "Make the most of your plan": one notification listing every weekly limit that resets soon with lots left.
    public static func reminder(_ meters: [CoachMeter], leftAtLeast: Double, now: Date, state: inout AlertState,
                                isEnabled: (AlertID) -> Bool, calendar: Calendar = .current) -> Alert? {
        let hour = calendar.component(.hour, from: now)
        guard (8..<21).contains(hour) else { return nil }
        var reminded = state.remindedFor ?? [:]
        var sentences: [String] = []
        for m in meters {
            let until = m.resetsAt.timeIntervalSince(now)
            guard remindWithin.contains(until), m.leftFraction >= leftAtLeast,
                  !sameWindow(reminded[m.key], m.resetsAt) else { continue }
            reminded[m.key] = m.resetsAt
            sentences.append("\(capitalizedFirst(m.name)) resets \(Fmt.resetPhrase(m.resetsAt, now: now, calendar: calendar)), and you still have \(m.leftText) left.")
        }
        state.remindedFor = reminded
        guard !sentences.isEmpty, isEnabled(.planReminder) else { return nil }
        return Alert(id: .planReminder, title: "Make the most of your plan", body: sentences.joined(separator: " "))
    }

    /// A heads-up, once per window, when the current pace would use up a weekly limit before it resets.
    /// Waits until 15% of the week has gone by, so one busy morning doesn't trigger it.
    public static func paceWarning(_ meters: [CoachMeter], now: Date, state: inout AlertState,
                                   isEnabled: (AlertID) -> Bool, calendar: Calendar = .current) -> Alert? {
        var warned = state.paceWarnedFor ?? [:]
        var sentences: [String] = []
        for m in meters {
            guard let pace = Pace.evaluate(usedFraction: m.usedFraction, resetsAt: m.resetsAt, windowLength: 7 * 86_400, now: now),
                  case .runsOut(let end) = pace.status, pace.elapsed >= 0.15,
                  !sameWindow(warned[m.key], m.resetsAt) else { continue }
            warned[m.key] = m.resetsAt
            sentences.append("At this rate you'll run out of \(m.name) \(Fmt.approximately(end, now: now, calendar: calendar)). It resets \(Fmt.resetPhrase(m.resetsAt, now: now, calendar: calendar)).")
        }
        state.paceWarnedFor = warned
        guard !sentences.isEmpty, isEnabled(.paceWarning) else { return nil }
        return Alert(id: .paceWarning, title: "On pace to run out early", body: sentences.joined(separator: " "))
    }

    /// The weekly recap, on the chosen day from 7 PM, from the saved numbers of the last 7 days.
    /// `weekday` uses the calendar's numbering (1 = Sunday).
    public static func recap(weekday: Int, now: Date, plan: ClaudePlan?, duetActive: Bool,
                             claudeHistory: [HistoryRecord], codexHistory: [CodexHistoryRecord],
                             state: inout AlertState, isEnabled: (AlertID) -> Bool, calendar: Calendar = .current) -> Alert? {
        guard calendar.component(.weekday, from: now) == weekday, calendar.component(.hour, from: now) >= 19 else { return nil }
        if let last = state.lastRecap, calendar.isDate(last, inSameDayAs: now) { return nil }
        guard let body = recapText(now: now, plan: plan, duetActive: duetActive, claudeHistory: claudeHistory,
                                   codexHistory: codexHistory, calendar: calendar) else { return nil }
        state.lastRecap = now
        guard isEnabled(.weeklyRecap) else { return nil }
        return Alert(id: .weeklyRecap, title: "Your week", body: body)
    }

    /// "Claude Max: 71% of a week's limit, busiest day Tuesday. Duet: $310 used. Codex: 34% of a week's limit.
    /// Everything lasted the whole week." nil when there are fewer than two days of numbers.
    public static func recapText(now: Date, plan: ClaudePlan?, duetActive: Bool, claudeHistory: [HistoryRecord],
                                 codexHistory: [CodexHistoryRecord], calendar: Calendar = .current) -> String? {
        let since = now.addingTimeInterval(-7 * 86_400)
        let claude = claudeHistory.filter { $0.date >= since && $0.date <= now }
        let codex = codexHistory.filter { $0.date >= since && $0.date <= now }
        let span = (claude.map(\.date) + codex.map(\.date))
        guard let first = span.min(), let last = span.max(), last.timeIntervalSince(first) >= 36 * 3_600 else { return nil }

        var parts: [String] = []
        var hitLimit = false
        let weekly = claude.compactMap { r in r.weekly.map { SeriesPoint(date: r.date, value: $0, windowEnd: r.weeklyResets) } }
        if weekly.count >= 2 {
            let days = DailyMath.perDayIncrease(weekly, calendar: calendar)
            let total = days.reduce(0) { $0 + $1.amount }
            var text = "\(plan.map { "Claude \($0.name)" } ?? "Claude"): \(Fmt.percent(total)) of a week's limit"
            if let busiest = days.max(by: { $0.amount < $1.amount }), busiest.amount >= 1 {
                text += ", busiest day \(weekdayName(busiest.day, calendar: calendar))"
            }
            parts.append(text + ".")
            if weekly.contains(where: { $0.value >= 99.5 }) { hitLimit = true }
        }
        if duetActive {
            let duet = claude.compactMap { r in r.duetUsed.map { SeriesPoint(date: r.date, value: $0, windowEnd: r.duetResets) } }
            if duet.count >= 2 {
                let total = DailyMath.perDayIncrease(duet, calendar: calendar).reduce(0) { $0 + $1.amount }
                var text = "Duet: \(Fmt.money(total)) used"
                if let limit = claude.last(where: { $0.duetLimit != nil })?.duetLimit { text += " (\(Fmt.limit(limit)) a week)" }
                parts.append(text + ".")
                if let limit = claude.last(where: { $0.duetLimit != nil })?.duetLimit,
                   claude.contains(where: { ($0.duetUsed ?? 0) >= limit - 0.005 }) { hitLimit = true }
            }
        }
        let cw = codex.compactMap { r in r.weekly.map { SeriesPoint(date: r.date, value: $0, windowEnd: r.weeklyResets) } }
        if cw.count >= 2 {
            let total = DailyMath.perDayIncrease(cw, calendar: calendar).reduce(0) { $0 + $1.amount }
            parts.append("Codex: \(Fmt.percent(total)) of a week's limit.")
            if cw.contains(where: { $0.value >= 99.5 }) { hitLimit = true }
        }
        guard !parts.isEmpty else { return nil }
        parts.append(hitLimit ? "You reached a limit at least once." : "Everything lasted the whole week.")
        return parts.joined(separator: " ")
    }

    static func sameWindow(_ a: Date?, _ b: Date) -> Bool {
        guard let a else { return false }
        return abs(a.timeIntervalSince(b)) < 1_800
    }

    static func capitalizedFirst(_ s: String) -> String { s.prefix(1).uppercased() + s.dropFirst() }

    static func weekdayName(_ day: Date, calendar: Calendar) -> String {
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.setLocalizedDateFormatFromTemplate("EEEE")
        return f.string(from: day)
    }
}

extension Fmt {
    /// "today at 8:21 PM", "tomorrow at 6 AM", "Sunday at 6 AM"
    public static func resetPhrase(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        let minute = calendar.component(.minute, from: date.addingTimeInterval(5))
        f.setLocalizedDateFormatFromTemplate(minute == 0 ? "j" : "jmm")
        let time = f.string(from: date.addingTimeInterval(5))
        if calendar.isDate(date, inSameDayAs: now) { return "today at \(time)" }
        if let t = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: t) { return "tomorrow at \(time)" }
        f.setLocalizedDateFormatFromTemplate("EEEE")
        return "\(f.string(from: date)) at \(time)"
    }
}
