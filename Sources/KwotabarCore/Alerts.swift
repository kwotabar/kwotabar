import Foundation

/// Every notification Kwotabar can send. Each one can be turned off in Settings.
public enum AlertID: String, CaseIterable, Codable, Sendable {
    case duet50, duet75, duet90, duet100
    case daily75, daily100
    case session80, session100
    case weekly75, weekly90
    case creditsOn
    case promoEnding, promoEnded
    case signedOut
    case formatChanged
    case codexSession80, codexSession100
    case codexWeekly75, codexWeekly90, codexWeekly100
    case codexResetExpiring
    case codexSignedOut
    // "Make the most of your plan"
    case planReminder, weeklyRecap, paceWarning
    case outage

    public var settingsLabel: String {
        switch self {
        case .duet50: return "50%"
        case .duet75, .daily75, .weekly75, .codexWeekly75: return "75%"
        case .duet90, .weekly90, .codexWeekly90: return "90%"
        case .duet100, .daily100, .session100, .codexSession100, .codexWeekly100: return "100%"
        case .session80, .codexSession80: return "80%"
        case .creditsOn: return "Usage credits turned on (could cost money)"
        case .promoEnding: return "Promotion ending (Jan 7)"
        case .promoEnded: return "Promotion has ended"
        case .signedOut: return "Signed out of Claude"
        case .formatChanged: return "Claude's data format changed"
        case .codexResetExpiring: return "Free Codex reset about to expire"
        case .codexSignedOut: return "Signed out of Codex"
        case .planReminder: return "Remind me before a weekly reset if lots is left"
        case .weeklyRecap: return "Weekly recap"
        case .paceWarning: return "Warn me if I'm on pace to run out early"
        case .outage: return "Tell me when Claude or OpenAI report an outage"
        }
    }
}

public struct Alert: Equatable, Sendable {
    public var id: AlertID
    public var title: String
    public var body: String

    public init(id: AlertID, title: String, body: String) {
        self.id = id
        self.title = title
        self.body = body
    }
}

/// What's remembered between refreshes so each alert fires at most once per reset window.
public struct AlertState: Codable, Equatable, Sendable {
    public struct Metric: Codable, Equatable, Sendable {
        public var windowEnd: Date?
        public var lastPercent: Double
        public var fired: [Int]
    }

    public var metrics: [String: Metric] = [:]
    public var creditsOnNotified = false
    public var promoEndingNotifiedFor: Date?
    public var promoEndedNotifiedFor: Date?
    public var signedOutNotified = false
    public var formatNotified = false
    // Optional so settings saved by earlier versions still load.
    public var codexSignedOutNotified: Bool?
    public var codexResetRemindedFor: Date?
    /// Reset time each "make the most of your plan" reminder was sent for, by meter.
    public var remindedFor: [String: Date]?
    /// Reset time each early run-out warning was sent for, by meter.
    public var paceWarnedFor: [String: Date]?
    public var lastRecap: Date?

    public init() {}
}

public struct AlertInput: Sendable {
    public var snapshot: UsageSnapshot?
    public var signedOut: Bool
    public var formatProblem: Bool
    /// Last known promotion end (kept even if the Duet object disappears).
    public var promotionEndsAt: Date?
    public var now: Date
    /// "Claude Max plan", for the weekly limit's alert.
    public var planName = "Claude plan"

    public init(snapshot: UsageSnapshot?, signedOut: Bool, formatProblem: Bool, promotionEndsAt: Date?, now: Date) {
        self.snapshot = snapshot
        self.signedOut = signedOut
        self.formatProblem = formatProblem
        self.promotionEndsAt = promotionEndsAt
        self.now = now
    }
}

public enum AlertEngine {
    public static func evaluate(_ input: AlertInput, state: inout AlertState,
                                isEnabled: (AlertID) -> Bool, calendar: Calendar = .current) -> [Alert] {
        var out: [Alert] = []
        let now = input.now

        // Signed out / signed back in.
        if input.signedOut {
            if !state.signedOutNotified {
                state.signedOutNotified = true
                if isEnabled(.signedOut) {
                    out.append(Alert(id: .signedOut, title: "Signed out of Claude",
                                     body: "Kwotabar can't read your usage. Click the menu bar ring and choose Sign in to Claude."))
                }
            }
        } else if input.snapshot != nil {
            state.signedOutNotified = false
        }

        // Data format.
        if input.formatProblem {
            if !state.formatNotified {
                state.formatNotified = true
                if isEnabled(.formatChanged) {
                    out.append(Alert(id: .formatChanged, title: "Claude's data format changed",
                                     body: "Kwotabar couldn't read some numbers. They're hidden rather than shown wrong."))
                }
            }
        } else if input.snapshot != nil {
            state.formatNotified = false
        }

        if let s = input.snapshot {
            if let d = s.duet {
                if let f = d.weeklyFraction {
                    let tail = [d.weeklyLeftForDisplay.map { "\(Fmt.money($0)) left" },
                                d.resetsAt.map { "Resets \(Fmt.weekdayTime($0))." }].compactMap { $0 }.joined(separator: ". ")
                    out += metric("duetWeekly", percent: f * 100, windowEnd: d.resetsAt, state: &state,
                                  thresholds: [(50, .duet50), (75, .duet75), (90, .duet90), (100, .duet100)],
                                  isEnabled: isEnabled) { pct in
                        Alert(id: .duet50, title: "Claude Duet credit \(pct)% used", body: tail)
                    }
                }
                if let f = d.dailyFraction {
                    let tail: String = {
                        var parts: [String] = []
                        if let left = d.dailyLeftForDisplay, let lim = d.dailyLimit { parts.append("\(Fmt.money(left)) left of \(Fmt.money(lim))") }
                        if case .running(let end) = d.dailyWindow(now: now) { parts.append("Window ends \(Fmt.countdown(to: end, now: now))") }
                        return parts.joined(separator: ". ")
                    }()
                    out += metric("duetDaily", percent: f * 100, windowEnd: d.dailyResetsAt, state: &state,
                                  thresholds: [(75, .daily75), (100, .daily100)], isEnabled: isEnabled) { pct in
                        Alert(id: .daily75, title: "Duet 24-hour limit \(pct)% used", body: tail)
                    }
                }
            }
            if let w = s.fiveHour, let p = w.displayPercent {
                let tail = w.resetsAt.map { "Resets \(Fmt.countdown(to: $0, now: now))." } ?? ""
                out += metric("fiveHour", percent: p, windowEnd: w.resetsAt, state: &state,
                              thresholds: [(80, .session80), (100, .session100)], isEnabled: isEnabled) { pct in
                    Alert(id: .session80, title: "5-hour session at \(pct)%", body: tail)
                }
            }
            if let w = s.sevenDay, let p = w.displayPercent {
                let tail = w.resetsAt.map { "Resets \(Fmt.weekdayTime($0))." } ?? ""
                out += metric("weekly", percent: p, windowEnd: w.resetsAt, state: &state,
                              thresholds: [(75, .weekly75), (90, .weekly90)], isEnabled: isEnabled) { pct in
                    Alert(id: .weekly75, title: "\(input.planName) weekly limit at \(pct)%", body: tail)
                }
            }

            switch s.creditsStatus {
            case .on:
                if !state.creditsOnNotified {
                    state.creditsOnNotified = true
                    if isEnabled(.creditsOn) {
                        out.append(Alert(id: .creditsOn, title: "Usage credits are ON",
                                         body: "Claude can now charge you for extra usage. Check Settings → Usage on claude.ai."))
                    }
                }
            case .off:
                state.creditsOnNotified = false
            case .unknown:
                break
            }
        }

        // Promotion ending (9 AM the day before it ends) and ended.
        if let end = input.promotionEndsAt {
            let endDay = calendar.startOfDay(for: end.addingTimeInterval(-1))
            let warnAt = calendar.date(byAdding: .day, value: -1, to: endDay)
                .flatMap { calendar.date(bySettingHour: 9, minute: 0, second: 0, of: $0) } ?? end.addingTimeInterval(-86_400)
            if now >= end {
                if state.promoEndedNotifiedFor != end {
                    state.promoEndedNotifiedFor = end
                    state.promoEndingNotifiedFor = end
                    if isEnabled(.promoEnded) {
                        out.append(Alert(id: .promoEnded, title: "Claude Duet promotion has ended",
                                         body: "The Duet promotional credit ended \(Fmt.monthDayTime(end, timeZone: calendar.timeZone))."))
                    }
                }
            } else if now >= warnAt, state.promoEndingNotifiedFor != end {
                state.promoEndingNotifiedFor = end
                if isEnabled(.promoEnding) {
                    let left = input.snapshot?.duet?.weeklyLeftForDisplay.map { " You have \(Fmt.money($0)) of credit left this week." } ?? ""
                    out.append(Alert(id: .promoEnding, title: "Claude Duet promotion ends tomorrow",
                                     body: "It ends \(Fmt.monthDayTime(end, timeZone: calendar.timeZone)).\(left)"))
                }
            }
        }
        return out
    }

    /// Codex alerts, evaluated after each Codex refresh. `signedOut` is true when Codex answered "signed out".
    public static func evaluateCodex(_ codex: CodexSnapshot?, signedOut: Bool, now: Date, state: inout AlertState,
                                     isEnabled: (AlertID) -> Bool) -> [Alert] {
        var out: [Alert] = []
        if signedOut {
            if state.codexSignedOutNotified != true {
                state.codexSignedOutNotified = true
                if isEnabled(.codexSignedOut) {
                    out.append(Alert(id: .codexSignedOut, title: "Signed out of Codex",
                                     body: "Kwotabar can't read your Codex limits. Sign in to Codex in the ChatGPT app or the Codex tool."))
                }
            }
            return out
        }
        guard let codex else { return out }
        state.codexSignedOutNotified = false

        if let w = codex.weekly {
            let tail = w.resetsAt.map { "Resets \(Fmt.weekdayTime($0))." } ?? ""
            out += metric("codexWeekly", percent: w.used, windowEnd: w.resetsAt, state: &state,
                          thresholds: [(75, .codexWeekly75), (90, .codexWeekly90), (100, .codexWeekly100)],
                          isEnabled: isEnabled) { pct in
                Alert(id: .codexWeekly75, title: "Codex weekly limit \(pct)% used", body: tail)
            }
        }
        if let w = codex.fiveHour {
            let tail = w.resetsAt.map { "Resets \(Fmt.countdown(to: $0, now: now))." } ?? ""
            out += metric("codexFiveHour", percent: w.used, windowEnd: w.resetsAt, state: &state,
                          thresholds: [(80, .codexSession80), (100, .codexSession100)], isEnabled: isEnabled) { pct in
                Alert(id: .codexSession80, title: "Codex 5-hour limit \(pct)% used", body: tail)
            }
        }
        // A free reset that runs out within a day: remind once, so it isn't wasted if you need it.
        if let expiry = codex.nextFreeResetExpiry, expiry > now, expiry.timeIntervalSince(now) <= 86_400,
           state.codexResetRemindedFor != expiry {
            state.codexResetRemindedFor = expiry
            if isEnabled(.codexResetExpiring) {
                out.append(Alert(id: .codexResetExpiring, title: "Your free Codex reset expires soon",
                                 body: "It expires \(Fmt.weekdayTime(expiry)). You can use it in Codex if you need it. Kwotabar never uses it."))
            }
        }
        return out
    }

    /// Fires the highest newly crossed (and enabled) threshold once per window. The window re-arms when its
    /// end time moves forward by more than 30 minutes or the value drops by 10 points or more (a reset).
    static func metric(_ key: String, percent: Double, windowEnd: Date?, state: inout AlertState,
                       thresholds: [(Int, AlertID)], isEnabled: (AlertID) -> Bool,
                       make: (Int) -> Alert) -> [Alert] {
        var m = state.metrics[key] ?? AlertState.Metric(windowEnd: windowEnd, lastPercent: percent, fired: [])
        let movedOn: Bool = {
            guard let old = m.windowEnd, let new = windowEnd else { return false }
            return new.timeIntervalSince(old) > 1_800
        }()
        if movedOn || percent < m.lastPercent - 10 {
            m.fired = []
        }
        if windowEnd != nil { m.windowEnd = windowEnd }
        m.lastPercent = percent

        let crossed = thresholds.filter { percent >= Double($0.0) - 0.0001 && !m.fired.contains($0.0) }
        m.fired.append(contentsOf: crossed.map { $0.0 })
        state.metrics[key] = m

        guard let best = crossed.last(where: { isEnabled($0.1) }) else { return [] }
        var alert = make(best.0)
        alert.id = best.1
        return [alert]
    }
}
