import Foundation

/// A status page's summary (`/api/v2/summary.json`, offered by both Claude's and OpenAI's status pages):
/// the overall status, the problems still open, and the parts that aren't working normally.
public struct StatusSummary: Equatable, Sendable {
    /// "none", "minor", "major", "critical" or "maintenance"
    public var indicator: String
    /// "Partial System Degradation"
    public var description: String
    /// Problems and maintenance still going on, newest first.
    public var incidents: [StatusIncident]
    /// Parts that aren't working normally right now.
    public var affected: [AffectedPart]

    public init(indicator: String, description: String, incidents: [StatusIncident] = [], affected: [AffectedPart] = []) {
        self.indicator = indicator
        self.description = description
        self.incidents = incidents
        self.affected = affected
    }

    public var isProblem: Bool { indicator != "none" }
    public var isOutage: Bool { indicator == "major" || indicator == "critical" }
}

public struct StatusIncident: Equatable, Sendable, Identifiable {
    public var id: String
    /// "Elevated error rates in ChatGPT, Codex"
    public var name: String
    /// "Investigating", "Identified", "Monitoring", "Maintenance"…
    public var stage: String
    public var started: Date?
    public var updated: Date?
    /// The newest update from the company's team.
    public var latest: String?

    public init(id: String, name: String, stage: String, started: Date? = nil, updated: Date? = nil, latest: String? = nil) {
        self.id = id
        self.name = name
        self.stage = stage
        self.started = started
        self.updated = updated
        self.latest = latest
    }
}

public struct AffectedPart: Equatable, Sendable {
    /// "ChatGPT Work"
    public var name: String
    /// "slower than usual", "partly down", "down", "under maintenance"
    public var state: String

    public init(name: String, state: String) {
        self.name = name
        self.state = state
    }
}

public enum StatusSummaryParser {
    /// nil when it isn't a status page's summary.
    public static func parse(_ data: Data) -> StatusSummary? {
        guard let root = JSON.object(from: data), let status = root.obj("status"),
              let indicator = status.str("indicator") else { return nil }
        var incidents: [StatusIncident] = []
        for raw in root.objs("incidents") ?? [] {
            let stage = raw.str("status")?.lowercased() ?? ""
            guard !["resolved", "postmortem", "completed"].contains(stage) else { continue }
            if let incident = incident(raw, stage: stageName(stage)) { incidents.append(incident) }
        }
        for raw in root.objs("scheduled_maintenances") ?? [] {
            let stage = raw.str("status")?.lowercased() ?? ""
            guard stage == "in_progress" || stage == "verifying" else { continue }
            if let incident = incident(raw, stage: "Maintenance") { incidents.append(incident) }
        }
        incidents.sort { ($0.started ?? .distantPast) > ($1.started ?? .distantPast) }

        var affected: [AffectedPart] = []
        for part in root.objs("components") ?? [] {
            // A group repeats what's in it; skip it, and any part listed twice.
            guard part.bool("group") != true, let name = part.str("name"),
                  let state = part.str("status")?.lowercased(), state != "operational",
                  !affected.contains(where: { $0.name == name }) else { continue }
            affected.append(AffectedPart(name: name, state: stateName(state)))
        }
        return StatusSummary(indicator: indicator.lowercased(), description: status.str("description") ?? "",
                             incidents: incidents, affected: affected)
    }

    private static func incident(_ raw: JSONObject, stage: String) -> StatusIncident? {
        guard let name = raw.str("name") else { return nil }
        let updates = (raw.objs("incident_updates") ?? [])
            .map { (when: $0.date("display_at") ?? $0.date("created_at"), body: $0.str("body")) }
            .sorted { ($0.when ?? .distantPast) > ($1.when ?? .distantPast) }
        let newest = updates.first { $0.body != nil }
        return StatusIncident(id: raw.str("id") ?? name, name: name, stage: stage,
                              started: raw.date("started_at") ?? raw.date("scheduled_for") ?? raw.date("created_at"),
                              updated: updates.first?.when ?? raw.date("updated_at"),
                              latest: newest?.body.map(oneLine))
    }

    /// "monitoring" → "Monitoring", "in_progress" → "In progress"
    static func stageName(_ raw: String) -> String {
        let words = raw.replacingOccurrences(of: "_", with: " ")
        return words.prefix(1).uppercased() + words.dropFirst()
    }

    static func stateName(_ raw: String) -> String {
        switch raw {
        case "degraded_performance": return "slower than usual"
        case "partial_outage": return "partly down"
        case "major_outage": return "down"
        case "under_maintenance": return "under maintenance"
        default: return raw.replacingOccurrences(of: "_", with: " ")
        }
    }

    /// Status updates can run over several lines; the dropdown shows them as one paragraph.
    static func oneLine(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

public extension Fmt {
    /// "1:43 PM" today, "Fri 3:15 PM" this week, "Dec 2, 3:15 PM" before that.
    static func when(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return time(date, timeZone: calendar.timeZone) }
        if now.timeIntervalSince(date) < 6 * 86_400 { return weekdayTime(date, timeZone: calendar.timeZone) }
        return monthDayTime(date, timeZone: calendar.timeZone)
    }
}
