import Foundation

/// Whether Duet dollar amounts are shown as what's left (the ring and bars empty as you use credit)
/// or what's used (they fill up).
public enum AmountStyle: String, CaseIterable, Codable, Sendable, Identifiable {
    case left, used

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .left: return "Left (empties as you use it)"
        case .used: return "Used (fills up as you use it)"
        }
    }

    /// "left" or "used", for text like "$498.46 left of $500.00".
    public var word: String { rawValue }

    /// The other one.
    public var opposite: AmountStyle { self == .left ? .used : .left }
}

extension DuetCredit {
    /// This week's Duet dollars to show: left (never below zero) or used (can pass the limit).
    public func weeklyAmount(_ style: AmountStyle) -> Double? {
        style == .left ? weeklyLeftForDisplay : weeklyUsed.map { max(0, $0) }
    }

    /// This 24-hour window's Duet dollars to show.
    public func dailyAmount(_ style: AmountStyle) -> Double? {
        style == .left ? dailyLeftForDisplay : dailyUsed
    }

    /// How full the weekly ring or bar should be (0…1).
    public func weeklyFill(_ style: AmountStyle) -> Double? {
        weeklyFraction.map { Self.fill(usedFraction: $0, style) }
    }

    /// How full the 24-hour bar should be (0…1).
    public func dailyFill(_ style: AmountStyle) -> Double? {
        dailyFraction.map { Self.fill(usedFraction: $0, style) }
    }

    public static func fill(usedFraction f: Double, _ style: AmountStyle) -> Double {
        let used = min(1, max(0, f))
        return style == .left ? 1 - used : used
    }
}
