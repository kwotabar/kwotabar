import Foundation

/// One reading of a counter that resets (Duet $ used, weekly %), with the end of its window.
public struct SeriesPoint: Equatable, Sendable {
    public var date: Date
    public var value: Double
    public var windowEnd: Date?

    public init(date: Date, value: Double, windowEnd: Date?) {
        self.date = date
        self.value = value
        self.windowEnd = windowEnd
    }
}

public struct DayAmount: Equatable, Sendable, Identifiable {
    /// Local midnight that starts the day.
    public var day: Date
    public var amount: Double
    public var id: Date { day }

    public init(day: Date, amount: Double) {
        self.day = day
        self.amount = amount
    }
}

public struct TypicalDay: Equatable, Sendable {
    public var averagePerDay: Double
    public var averagePerActiveDay: Double?
    public var days: Int
    public var activeDays: Int
}

public enum DailyMath {
    /// True if the counter reset between two readings: the window end moved forward by more
    /// than an hour, or (when window ends aren't known) the value went down.
    public static func isReset(from a: SeriesPoint, to b: SeriesPoint) -> Bool {
        if let ea = a.windowEnd, let eb = b.windowEnd {
            return eb.timeIntervalSince(ea) > 3_600
        }
        return b.value < a.value - 0.01
    }

    /// How much the counter went up on each local calendar day, from the changes between readings.
    /// Across a reset, the new reading counts from zero (everything used since the reset).
    /// Every day from the first reading to the last is listed, including days with nothing.
    public static func perDayIncrease(_ points: [SeriesPoint], calendar: Calendar) -> [DayAmount] {
        let pts = points.sorted { $0.date < $1.date }
        guard let first = pts.first, let last = pts.last else { return [] }
        var totals: [Date: Double] = [:]
        var day = calendar.startOfDay(for: first.date)
        let lastDay = calendar.startOfDay(for: last.date)
        while day <= lastDay {
            totals[day] = 0
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        for i in pts.indices.dropFirst() {
            let a = pts[i - 1], b = pts[i]
            let increase = isReset(from: a, to: b) ? max(0, b.value) : max(0, b.value - a.value)
            totals[calendar.startOfDay(for: b.date), default: 0] += increase
        }
        return totals.map { DayAmount(day: $0.key, amount: $0.value) }.sorted { $0.day < $1.day }
    }

    public static func typicalDay(_ perDay: [DayAmount], activeThreshold: Double) -> TypicalDay? {
        guard !perDay.isEmpty else { return nil }
        let total = perDay.reduce(0) { $0 + $1.amount }
        let active = perDay.filter { $0.amount > activeThreshold }
        return TypicalDay(averagePerDay: total / Double(perDay.count),
                          averagePerActiveDay: active.isEmpty ? nil : active.reduce(0) { $0 + $1.amount } / Double(active.count),
                          days: perDay.count,
                          activeDays: active.count)
    }

    /// Estimated value at the end of the window. Uses the typical daily rate from history when there
    /// are at least 2 days of it; otherwise this window's own pace once a day has passed; else nil.
    public static func projectAtWindowEnd(current: Double, windowEnd: Date, now: Date,
                                          typical: TypicalDay?, windowLength: TimeInterval = 7 * 86_400) -> Double? {
        let remainingDays = max(0, windowEnd.timeIntervalSince(now)) / 86_400
        if let t = typical, t.days >= 2 {
            return current + t.averagePerDay * remainingDays
        }
        let elapsedDays = now.timeIntervalSince(windowEnd.addingTimeInterval(-windowLength)) / 86_400
        if elapsedDays >= 1 {
            return current + current / elapsedDays * remainingDays
        }
        return nil
    }
}

/// Everything the dashboard's "Typical day" and charts need, computed from saved history.
public struct Insights: Equatable, Sendable {
    public var duetPerDay: [DayAmount] = []
    public var duetTypical: TypicalDay?
    public var projectedDuetAtReset: Double?
    public var weeklyPerDay: [DayAmount] = []
    public var weeklyTypical: TypicalDay?
    public var projectedWeeklyAtReset: Double?

    public init() {}

    /// - Parameter lookbackDays: how many days of history the averages use.
    public static func compute(records: [HistoryRecord], snapshot: UsageSnapshot?, now: Date,
                               calendar: Calendar, lookbackDays: Int = 28) -> Insights {
        var out = Insights()
        let since = now.addingTimeInterval(-Double(lookbackDays) * 86_400)
        let recent = records.filter { $0.date >= since && $0.date <= now }

        let duetPoints = recent.compactMap { r in r.duetUsed.map { SeriesPoint(date: r.date, value: $0, windowEnd: r.duetResets) } }
        out.duetPerDay = DailyMath.perDayIncrease(duetPoints, calendar: calendar)
        out.duetTypical = DailyMath.typicalDay(out.duetPerDay, activeThreshold: 0.01)

        let weeklyPoints = recent.compactMap { r in r.weekly.map { SeriesPoint(date: r.date, value: $0, windowEnd: r.weeklyResets) } }
        out.weeklyPerDay = DailyMath.perDayIncrease(weeklyPoints, calendar: calendar)
        out.weeklyTypical = DailyMath.typicalDay(out.weeklyPerDay, activeThreshold: 0.1)

        if let d = snapshot?.duet, let used = d.weeklyUsed, let end = d.resetsAt {
            out.projectedDuetAtReset = DailyMath.projectAtWindowEnd(current: used, windowEnd: end, now: now, typical: out.duetTypical)
        }
        if let w = snapshot?.sevenDay, let p = w.bestPercent, let end = w.resetsAt {
            out.projectedWeeklyAtReset = DailyMath.projectAtWindowEnd(current: p, windowEnd: end, now: now, typical: out.weeklyTypical)
        }
        return out
    }
}
