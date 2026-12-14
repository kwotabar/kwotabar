import Foundation

/// What the short text next to the menu bar ring shows.
public enum MenuLabelChoice: String, CaseIterable, Codable, Sendable, Identifiable {
    // "duetLeft" is kept as the saved name so existing settings still load; it follows the
    // left/used choice.
    case duetLeft, fiveHour, weekly, mostUrgent

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .duetLeft: return "Duet $"
        case .fiveHour: return "5-hour %"
        case .weekly: return "Weekly %"
        case .mostUrgent: return "Most urgent"
        }
    }
}

public enum MenuLabel {
    /// The item closest to its limit, as (percent used, label). Duet dollars follow the left/used choice.
    public static func mostUrgent(_ s: UsageSnapshot, now: Date, style: AmountStyle = .left) -> (percent: Double, label: String)? {
        var items: [(Double, String)] = []
        if let d = s.duet {
            if let f = d.weeklyFraction, let amount = d.weeklyAmount(style) { items.append((f * 100, Fmt.money(amount))) }
            if case .running = d.dailyWindow(now: now), let f = d.dailyFraction, let amount = d.dailyAmount(style) {
                items.append((f * 100, "24h " + Fmt.money(amount)))
            }
        }
        if let p = s.fiveHour?.displayPercent { items.append((p, "5h " + Fmt.percent(p))) }
        if let p = s.sevenDay?.displayPercent { items.append((p, "Wk " + Fmt.percent(p))) }
        // Stable: the first of equally urgent items wins.
        var best: (Double, String)?
        for item in items where best == nil || item.0 > best!.0 { best = item }
        return best.map { (percent: $0.0, label: $0.1) }
    }

    public static func text(_ choice: MenuLabelChoice, snapshot s: UsageSnapshot, now: Date,
                            style: AmountStyle = .left) -> String {
        switch choice {
        case .duetLeft:
            return s.duet?.weeklyAmount(style).map(Fmt.money) ?? "—"
        case .fiveHour:
            return s.fiveHour?.displayPercent.map { "5h " + Fmt.percent($0) } ?? "5h —"
        case .weekly:
            return s.sevenDay?.displayPercent.map { "Wk " + Fmt.percent($0) } ?? "Wk —"
        case .mostUrgent:
            return mostUrgent(s, now: now, style: style)?.label ?? "—"
        }
    }
}
