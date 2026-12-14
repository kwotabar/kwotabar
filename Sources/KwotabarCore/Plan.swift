import Foundation

/// Which Claude plan an organization is on, read from the organization list (`capabilities`,
/// `rate_limit_tier`). Unknown values give nil, and the app then just says "Claude plan".
public enum ClaudePlan: String, Codable, Sendable, CaseIterable {
    case free, pro, max, team, enterprise

    /// "Pro", "Max", "Team"
    public var name: String {
        switch self {
        case .free: return "Free"
        case .pro: return "Pro"
        case .max: return "Max"
        case .team: return "Team"
        case .enterprise: return "Enterprise"
        }
    }

    public static func detect(capabilities: [String], rateLimitTier: String?, ravenType: String?) -> ClaudePlan? {
        let caps = Set(capabilities.map { $0.lowercased() })
        let tier = rateLimitTier?.lowercased() ?? ""
        let raven = ravenType?.lowercased() ?? ""
        if caps.contains("claude_max") || tier.contains("max") { return .max }
        if caps.contains("raven") || tier.contains("raven") || !raven.isEmpty {
            return raven.contains("enterprise") || caps.contains("enterprise") ? .enterprise : .team
        }
        if caps.contains("claude_pro") || tier.contains("pro") { return .pro }
        if caps.contains("chat") || tier.contains("claude_ai") || tier.contains("free") { return .free }
        return nil
    }

    /// "Max 20x" or "Max 5x" when the tier says which; otherwise just the plan's name.
    public static func detail(_ plan: ClaudePlan?, rateLimitTier: String?) -> String? {
        guard let plan else { return nil }
        let tier = rateLimitTier?.lowercased() ?? ""
        if plan == .max {
            if tier.contains("20x") { return "Max 20x" }
            if tier.contains("5x") { return "Max 5x" }
        }
        return plan.name
    }
}
