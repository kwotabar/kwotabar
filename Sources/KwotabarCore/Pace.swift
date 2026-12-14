import Foundation

/// Will a limit last until it resets? Compares how much is used with how much of the window has gone by,
/// and, at the current rate, when it would run out.
public struct Pace: Equatable, Sendable {
    public enum Status: Equatable, Sendable {
        /// Well behind an even pace.
        case plenty
        /// About on pace.
        case onTrack
        /// Ahead of an even pace, but it still lasts until the reset.
        case ahead
        /// At this rate it runs out before the reset.
        case runsOut(Date)
        /// Already used up.
        case reached
    }

    /// How much of the window has gone by, 0…1. An even pace would have used this much.
    public var elapsed: Double
    public var status: Status
    /// "week", "day", "session"
    public var period: String

    /// nil when there's no reset time or the window length is unknown.
    public static func evaluate(usedFraction: Double, resetsAt: Date?, windowLength: TimeInterval, now: Date) -> Pace? {
        guard let resetsAt, windowLength > 0 else { return nil }
        let remaining = resetsAt.timeIntervalSince(now)
        guard remaining > 0 else { return nil }
        let e = min(1, max(0, 1 - remaining / windowLength))
        let u = min(1, max(0, usedFraction))
        let period = periodName(windowLength)
        if u >= 0.999 { return Pace(elapsed: e, status: .reached, period: period) }
        // Use is rarely even (nights and weekends are quiet), so only warn when clearly ahead of an even pace.
        // Early in a window a little use looks like a lot, so light use then is never a warning.
        let early = e < 0.1 && u < 0.25
        let status: Status
        if early {
            status = u <= 0.1 ? .plenty : .onTrack
        } else if u >= e + 0.10, e > 0 {
            // At the rate so far, the rest lasts this long.
            let secondsToFull = (1 - u) * (e * windowLength) / u
            status = .runsOut(now.addingTimeInterval(secondsToFull))
        } else if u > e + 0.05 {
            status = .ahead
        } else if u <= e - 0.15 {
            status = .plenty
        } else {
            status = .onTrack
        }
        return Pace(elapsed: e, status: status, period: period)
    }

    static func periodName(_ length: TimeInterval) -> String {
        switch length {
        case 6.5 * 86_400 ... 7.5 * 86_400: return "week"
        case 23 * 3_600 ... 25 * 3_600: return "day"
        case 4.5 * 3_600 ... 5.5 * 3_600: return "session"
        default: return "period"
        }
    }

    public var isWarning: Bool { if case .runsOut = status { return true } else { return false } }

    /// "On track. Plenty left for the week." … "Ahead of pace. At this rate you'll run out Friday around 3 PM."
    public func text(now: Date, calendar: Calendar = .current) -> String? {
        switch status {
        case .plenty: return "On track. Plenty left for the \(period)."
        case .onTrack: return "On track. Should last until it resets."
        case .ahead: return "A little ahead of pace, but it should last until it resets."
        case .runsOut(let d): return "Ahead of pace. At this rate you'll run out \(Fmt.approximately(d, now: now, calendar: calendar))."
        case .reached: return nil
        }
    }

    /// Where the "even pace" mark goes on a meter that fills with use (used) or empties (left).
    public func marker(_ style: AmountStyle) -> Double { style == .left ? 1 - elapsed : elapsed }
}

extension Fmt {
    /// "in about 25 minutes", "in about 2 hours", "around 3 PM today", "tomorrow around 9 AM", "Friday around 3 PM".
    public static func approximately(_ date: Date, now: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        let s = date.timeIntervalSince(now)
        if s < 55 * 60 { return "in about \(max(5, Int((s / 300).rounded()) * 5)) minutes" }
        if s < 3 * 3_600 {
            let h = Int((s / 3_600).rounded())
            return h <= 1 ? "in about an hour" : "in about \(h) hours"
        }
        // Round to the nearest hour.
        let rounded = Date(timeIntervalSinceReferenceDate: (date.timeIntervalSinceReferenceDate / 3_600).rounded() * 3_600)
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.locale = locale
        f.setLocalizedDateFormatFromTemplate("j")
        let hour = f.string(from: rounded)
        if calendar.isDate(rounded, inSameDayAs: now) { return "around \(hour) today" }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(rounded, inSameDayAs: tomorrow) {
            return "tomorrow around \(hour)"
        }
        f.setLocalizedDateFormatFromTemplate("EEEE")
        return "\(f.string(from: rounded)) around \(hour)"
    }
}
