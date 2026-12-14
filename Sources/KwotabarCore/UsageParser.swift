import Foundation

/// Problems worth telling the user about, found while reading a /usage response.
public enum FormatIssue: String, Equatable, Sendable {
    /// No Duet credit object was found anywhere in the response.
    case duetMissing
    /// Neither the 5-hour nor the weekly limit could be read.
    case planLimitsMissing
}

public struct UsageParseResult: Equatable, Sendable {
    public var snapshot: UsageSnapshot
    public var issues: [FormatIssue]

    public init(snapshot: UsageSnapshot, issues: [FormatIssue]) {
        self.snapshot = snapshot
        self.issues = issues
    }
}

/// Reads claude.ai's /api/organizations/{orgId}/usage response.
/// Every field is optional and unknown fields are ignored, so a format change never crashes the app.
public enum UsageParser {
    /// Nil only when the data isn't a JSON object at all.
    public static func parse(_ data: Data) -> UsageParseResult? {
        guard let root = JSON.object(from: data) else { return nil }
        return parse(root)
    }

    public static func parse(_ root: JSONObject) -> UsageParseResult {
        var snap = UsageSnapshot()
        let limits = root.objs("limits") ?? []

        snap.fiveHour = window(root.obj("five_hour"))
            ?? limitWindow(limits.first { $0.str("kind") == "session" })
        snap.sevenDay = window(root.obj("seven_day"))
            ?? limitWindow(limits.first { $0.str("kind") == "weekly_all" })
        snap.scoped = limits
            .filter { $0.str("kind") == "weekly_scoped" || ($0.str("group") == "weekly" && $0.obj("scope") != nil) }
            .compactMap { entry -> ScopedLimit? in
                guard let w = limitWindow(entry) else { return nil }
                return ScopedLimit(name: scopeName(entry.obj("scope")), window: w)
            }

        if let (key, obj) = findDuet(in: root) {
            snap.duet = duet(from: obj, key: key)
        }

        if let b = root.obj("seven_day_breakdown") {
            let rows: [BreakdownRow] = (b.objs("rows") ?? []).compactMap { r in
                guard let key = r.str("key") ?? r.str("display_name") else { return nil }
                return BreakdownRow(key: key,
                                    displayName: r.str("display_name") ?? prettify(key),
                                    percent: r.num("percent"),
                                    percentOfLimit: r.num("percent_of_limit"))
            }
            snap.breakdown = WeeklyBreakdown(windowStartedAt: b.date("window_started_at"), rows: rows)
        }

        snap.extraUsageEnabled = root.obj("extra_usage")?.bool("is_enabled")
        snap.spendEnabled = root.obj("spend")?.bool("enabled")

        if let m = root.obj("meter") {
            let d = Meter()
            snap.meter = Meter(showFrom: m.num("show_from") ?? d.showFrom,
                               warning: m.num("warning") ?? d.warning,
                               critical: m.num("critical") ?? d.critical)
        }

        var issues: [FormatIssue] = []
        if snap.duet == nil { issues.append(.duetMissing) }
        if !snap.hasPlanLimits { issues.append(.planLimitsMissing) }
        return UsageParseResult(snapshot: snap, issues: issues)
    }

    /// Finds the Duet credit by its shape. Prefers "maple_sundial"; otherwise any top-level object
    /// that has limit_dollars + remaining_dollars + daily_limit_dollars.
    public static func findDuet(in root: JSONObject) -> (String, JSONObject)? {
        if let preferred = root.obj("maple_sundial"),
           preferred.has("limit_dollars") || preferred.has("remaining_dollars") || preferred.has("daily_limit_dollars") {
            return ("maple_sundial", preferred)
        }
        for key in root.keys.sorted() {
            guard let o = root.obj(key) else { continue }
            if o.has("limit_dollars") && o.has("remaining_dollars") && o.has("daily_limit_dollars") {
                return (key, o)
            }
        }
        return nil
    }

    static func duet(from o: JSONObject, key: String) -> DuetCredit {
        DuetCredit(sourceKey: key,
                   limit: o.num("limit_dollars"),
                   usedRaw: o.num("used_dollars"),
                   remainingRaw: o.num("remaining_dollars"),
                   dailyLimit: o.num("daily_limit_dollars"),
                   dailyRemaining: o.num("daily_remaining_dollars"),
                   dailyResetsAt: o.date("daily_resets_at"),
                   started: o.bool("started"),
                   state: o.str("state"),
                   lockedReason: o.str("locked_reason"),
                   availableAgainAt: o.date("available_again_at"),
                   resetsAt: o.date("resets_at"),
                   endsAt: o.date("ends_at"))
        // total_used_dollars is deliberately not read: its meaning isn't known.
    }

    static func window(_ o: JSONObject?) -> LimitWindow? {
        guard let o else { return nil }
        let w = LimitWindow(percent: o.num("utilization"),
                            precisePercent: o.num("utilization_precise"),
                            resetsAt: o.date("resets_at"))
        return (w.percent == nil && w.precisePercent == nil) ? nil : w
    }

    static func limitWindow(_ o: JSONObject?) -> LimitWindow? {
        guard let o else { return nil }
        let w = LimitWindow(percent: o.num("percent"),
                            precisePercent: o.num("percent_precise"),
                            resetsAt: o.date("resets_at"))
        return (w.percent == nil && w.precisePercent == nil) ? nil : w
    }

    static func scopeName(_ scope: JSONObject?) -> String {
        if let n = scope?.obj("model")?.str("display_name") { return n }
        if let n = scope?.obj("surface")?.str("display_name") { return n }
        if let n = scope?.str("surface") { return prettify(n) }
        return "Model"
    }

    static func prettify(_ key: String) -> String {
        key.split(separator: "_").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }
}
