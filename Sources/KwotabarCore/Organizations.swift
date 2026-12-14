import Foundation

public struct Organization: Equatable, Sendable, Identifiable, Hashable {
    public var id: String
    public var name: String
    /// Free, Pro, Max, Team or Enterprise, when Claude says.
    public var plan: ClaudePlan?
    /// "Max 20x"
    public var planDetail: String?

    public init(id: String, name: String, plan: ClaudePlan? = nil, planDetail: String? = nil) {
        self.id = id
        self.name = name
        self.plan = plan
        self.planDetail = planDetail
    }
}

public enum OrganizationParser {
    /// Reads GET /api/organizations. Accepts a bare array or an object wrapping one.
    public static func parse(_ data: Data) -> [Organization]? {
        guard let value = JSON.value(from: data) else { return nil }
        let list: [JSONObject]
        if let arr = value as? [Any] {
            list = arr.compactMap { $0 as? JSONObject }
        } else if let obj = value as? JSONObject,
                  let arr = obj.objs("organizations") ?? obj.objs("data") ?? obj.objs("results") {
            list = arr
        } else {
            return nil
        }
        return list.compactMap { o in
            guard let id = o.str("uuid") ?? o.str("id") else { return nil }
            let caps = (o["capabilities"] as? [Any])?.compactMap { $0 as? String } ?? []
            let tier = o.str("rate_limit_tier")
            let plan = ClaudePlan.detect(capabilities: caps, rateLimitTier: tier, ravenType: o.str("raven_type"))
            return Organization(id: id, name: o.str("name") ?? "Organization", plan: plan,
                                planDetail: ClaudePlan.detail(plan, rateLimitTier: tier))
        }
    }
}

/// One organization and what its /usage request returned.
public struct OrganizationCandidate: Equatable, Sendable {
    public var organization: Organization
    public var usage: UsageParseResult?

    public init(organization: Organization, usage: UsageParseResult?) {
        self.organization = organization
        self.usage = usage
    }

    /// Has the 5-hour/weekly limits AND the Duet credit.
    public var qualifies: Bool {
        guard let s = usage?.snapshot else { return false }
        return s.hasPlanLimits && s.duet != nil
    }
}

public enum OrganizationChooser {
    /// Picks which organization to show. A remembered choice wins if it still answered;
    /// otherwise the first one with the plan limits and the Duet credit; then the first with
    /// plan limits; then the first that answered at all.
    public static func choose(_ candidates: [OrganizationCandidate], remembered: String?) -> String? {
        if let r = remembered, candidates.contains(where: { $0.organization.id == r && $0.usage != nil }) {
            return r
        }
        if let c = candidates.first(where: { $0.qualifies }) { return c.organization.id }
        if let c = candidates.first(where: { $0.usage?.snapshot.hasPlanLimits == true }) { return c.organization.id }
        return candidates.first(where: { $0.usage != nil })?.organization.id
    }
}
