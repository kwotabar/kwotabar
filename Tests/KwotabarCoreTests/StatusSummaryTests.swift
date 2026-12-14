import XCTest
@testable import KwotabarCore

final class StatusSummaryTests: XCTestCase {
    func testReadsAnOpenProblemFromOpenAIsStatusPage() throws {
        let s = try XCTUnwrap(StatusSummaryParser.parse(try Fixture.data("status-openai-summary")))
        XCTAssertEqual(s.indicator, "minor")
        XCTAssertEqual(s.description, "Partial System Degradation")
        XCTAssertTrue(s.isProblem)
        XCTAssertFalse(s.isOutage)
        XCTAssertEqual(s.incidents.count, 1)
        let incident = try XCTUnwrap(s.incidents.first)
        XCTAssertEqual(incident.name, "Elevated error rates in ChatGPT, Codex")
        XCTAssertEqual(incident.stage, "Monitoring")
        XCTAssertEqual(incident.started, ISODate.parse("2026-12-13T21:43:07Z"))
        XCTAssertEqual(incident.updated, ISODate.parse("2026-12-13T21:56:13Z"))
        XCTAssertEqual(incident.latest, "We’ve applied a mitigation and are monitoring the affected services to confirm recovery.")
        XCTAssertEqual(s.affected, [AffectedPart(name: "ChatGPT Work", state: "slower than usual")])
    }

    func testReadsAllClearFromClaudesStatusPage() throws {
        let s = try XCTUnwrap(StatusSummaryParser.parse(try Fixture.data("status-claude-summary")))
        XCTAssertEqual(s.indicator, "none")
        XCTAssertFalse(s.isProblem)
        XCTAssertTrue(s.incidents.isEmpty)
        XCTAssertTrue(s.affected.isEmpty)
    }

    func testKeepsOnlyWhatIsStillGoingOn() throws {
        let json = """
        {"status": {"indicator": "major", "description": "Partial System Outage"},
         "components": [
           {"name": "claude.ai", "status": "partial_outage", "group": false},
           {"name": "Claude on Cloud Platforms", "status": "major_outage", "group": true},
           {"name": "Claude Code", "status": "major_outage"},
           {"name": "Claude Code", "status": "major_outage"},
           {"name": "Claude API", "status": "operational"}],
         "incidents": [
           {"id": "a", "name": "Old problem", "status": "resolved", "started_at": "2026-12-11T00:49:32.182Z"},
           {"id": "b", "name": "Errors on claude.ai", "status": "identified", "started_at": "2026-12-13T20:00:00.5Z",
            "incident_updates": [
              {"body": "Looking into it.", "display_at": "2026-12-13T20:01:00.1Z"},
              {"body": "Found the cause.\\n\\nFixing   it now.", "display_at": "2026-12-13T20:30:00.25Z"}]}],
         "scheduled_maintenances": [
           {"id": "m1", "name": "Database upgrade", "status": "in_progress", "scheduled_for": "2026-12-13T21:00:00Z"},
           {"id": "m2", "name": "Next week's work", "status": "scheduled", "scheduled_for": "2026-12-20T21:00:00Z"}]}
        """
        let s = try XCTUnwrap(StatusSummaryParser.parse(Data(json.utf8)))
        XCTAssertTrue(s.isOutage)
        XCTAssertEqual(s.incidents.map(\.name), ["Database upgrade", "Errors on claude.ai"], "newest first, resolved and future left out")
        XCTAssertEqual(s.incidents[0].stage, "Maintenance")
        XCTAssertEqual(s.incidents[1].stage, "Identified")
        XCTAssertEqual(s.incidents[1].latest, "Found the cause. Fixing it now.", "newest update, as one paragraph")
        XCTAssertEqual(s.incidents[1].updated, ISODate.parse("2026-12-13T20:30:00.25Z"))
        XCTAssertEqual(s.affected, [AffectedPart(name: "claude.ai", state: "partly down"),
                                    AffectedPart(name: "Claude Code", state: "down")])
    }

    func testIsNotFooledByOtherPages() {
        XCTAssertNil(StatusSummaryParser.parse(Data("<!DOCTYPE html><html></html>".utf8)))
        XCTAssertNil(StatusSummaryParser.parse(Data("{\"page\": {}}".utf8)))
    }

    func testSaysWhenInShortWords() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let now = try XCTUnwrap(ISODate.parse("2026-12-14T04:48:00Z"))   // Sun Dec 13, 8:48 PM in Los Angeles
        XCTAssertTrue(Fmt.when(try XCTUnwrap(ISODate.parse("2026-12-13T21:43:07Z")), now: now, calendar: calendar).contains("1:43"))
        XCTAssertTrue(Fmt.when(try XCTUnwrap(ISODate.parse("2026-12-11T20:00:00Z")), now: now, calendar: calendar).contains("Fri"))
        XCTAssertTrue(Fmt.when(try XCTUnwrap(ISODate.parse("2026-12-01T20:00:00Z")), now: now, calendar: calendar).contains("Dec"))
    }
}
