import Foundation

/// Text formatting shared by the menu bar, popover, dashboard and notifications.
public enum Fmt {
    private static let moneyFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .currency
        f.currencyCode = "USD"
        f.locale = Locale(identifier: "en_US")
        f.minimumFractionDigits = 2
        f.maximumFractionDigits = 2
        return f
    }()

    /// "$498.46". Values are kept fractional everywhere else and only rounded here.
    public static func money(_ value: Double) -> String {
        let v = abs(value) < 0.005 ? 0 : value
        return moneyFormatter.string(from: NSNumber(value: v)) ?? String(format: "$%.2f", v)
    }

    /// A limit: "$500" when it's a whole number of dollars, otherwise "$62.50".
    public static func limit(_ value: Double) -> String {
        let m = money(value)
        return m.hasSuffix(".00") ? String(m.dropLast(3)) : m
    }

    /// "102.46", "1,250.00"
    public static func number(_ value: Double) -> String {
        numberFormatter.string(from: NSNumber(value: abs(value) < 0.005 ? 0 : value)) ?? String(format: "%.2f", value)
    }

    private static let numberFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.locale = Locale(identifier: "en_US")
        f.minimumFractionDigits = 2
        f.maximumFractionDigits = 2
        return f
    }()

    /// "62%"
    public static func percent(_ value: Double) -> String {
        "\(Int(max(0, value).rounded()))%"
    }

    /// "6d 20h", "18h 20m", "12m", "under 1m".
    public static func duration(_ seconds: TimeInterval) -> String {
        if seconds < 60 { return "under 1m" }
        let total = Int(seconds)
        let d = total / 86_400
        let h = (total % 86_400) / 3_600
        let m = (total % 3_600) / 60
        if d > 0 { return "\(d)d \(h)h" }
        if h > 0 { return "\(h)h \(m)m" }
        return "\(m)m"
    }

    /// "in 6d 20h" or "now".
    public static func countdown(to date: Date, now: Date) -> String {
        let s = date.timeIntervalSince(now)
        return s <= 0 ? "now" : "in " + duration(s)
    }

    /// "Sun 6:00 AM". Claude's reset times arrive a fraction of a second early (13:59:59.69), so a time
    /// within 5 seconds of the next minute shows as that minute. Anything else keeps its minute (8:21:51 → 8:21).
    public static func weekdayTime(_ date: Date, timeZone: TimeZone = .current, locale: Locale = .current) -> String {
        let t = date.timeIntervalSince1970
        let intoMinute = t - (t / 60).rounded(.down) * 60
        let shown = intoMinute >= 55 ? Date(timeIntervalSince1970: (t / 60).rounded(.up) * 60) : date
        return formatter("EEEjmm", timeZone, locale).string(from: shown)
    }

    /// "Jan 8"
    public static func monthDay(_ date: Date, timeZone: TimeZone = .current, locale: Locale = .current) -> String {
        formatter("MMMd", timeZone, locale).string(from: date)
    }

    /// "Jan 8, 11:59 PM"
    public static func monthDayTime(_ date: Date, timeZone: TimeZone = .current, locale: Locale = .current) -> String {
        formatter("MMMdjmm", timeZone, locale).string(from: date)
    }

    /// "10:42 AM"
    public static func time(_ date: Date, timeZone: TimeZone = .current, locale: Locale = .current) -> String {
        formatter("jmm", timeZone, locale).string(from: date)
    }

    /// "just now", "4 min ago", "2 h ago", or a date.
    public static func ago(_ date: Date, now: Date) -> String {
        let s = now.timeIntervalSince(date)
        if s < 60 { return "just now" }
        if s < 3_600 { return "\(Int(s / 60)) min ago" }
        if s < 86_400 { return "\(Int(s / 3_600)) h ago" }
        return monthDayTime(date)
    }

    private static var cache: [String: DateFormatter] = [:]
    private static let lock = NSLock()

    private static func formatter(_ template: String, _ tz: TimeZone, _ locale: Locale) -> DateFormatter {
        let key = "\(template)|\(tz.identifier)|\(locale.identifier)"
        lock.lock(); defer { lock.unlock() }
        if let f = cache[key] { return f }
        let f = DateFormatter()
        f.locale = locale
        f.timeZone = tz
        f.setLocalizedDateFormatFromTemplate(template)
        cache[key] = f
        return f
    }
}
