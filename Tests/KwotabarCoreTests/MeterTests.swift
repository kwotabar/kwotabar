import Foundation
import XCTest
@testable import KwotabarCore

final class MeterTests: XCTestCase {
    private var now: Date { date("2026-12-13T19:59:59Z") }

    private func codex(_ name: String) throws -> CodexSnapshot {
        let reply = try XCTUnwrap(CodexRPC.reply(to: 2, line: try Fixture.data(name)))
        guard case .ok(let s) = CodexRPC.outcome(reply) else { throw XCTSkip("no numbers") }
        return s
    }

    func testMainShowsDuetPlanAndCodex() throws {
        let s = try Fixture.usage("usage-2026-12-13").snapshot

        let duet = try XCTUnwrap(Meters.duet(s, set: .main, style: .used, now: now))
        XCTAssertEqual(duet.items.map(\.title), ["Duet"])
        XCTAssertEqual(duet.items.first?.value, "$1.54")
        XCTAssertEqual(duet.items.first?.detail, "used of $500")
        XCTAssertTrue(duet.lines.isEmpty)

        let max = try XCTUnwrap(Meters.plan(s, set: .main, style: .used, now: now))
        XCTAssertEqual(max.items.map(\.title), ["Weekly"])
        XCTAssertEqual(max.items.first?.value, "0%")
        XCTAssertEqual(max.items.first?.detail, "used of weekly")
        XCTAssertEqual(max.lines.map(\.text), ["5-hour session: 1% used, resets in 2h 10m"])
        XCTAssertEqual(max.lines.first?.level, .normal, "the 5-hour line is information, not a warning")
        XCTAssertEqual(max.level, .normal)

        let c = Meters.codex(try codex("codex-ratelimits-2026-12-13"), set: .main, style: .used, now: now)
        XCTAssertEqual(c.items.map(\.title), ["Weekly"])
        XCTAssertEqual(c.items.first?.value, "1%")
        XCTAssertEqual(c.items.first?.fill ?? 0, 0.01, accuracy: 0.0001)

        XCTAssertEqual(Fmt.limit(500), "$500")
        XCTAssertEqual(Fmt.limit(62.5), "$62.50")
    }

    func testAllLimitsShowsEveryMeter() throws {
        let s = try Fixture.usage("usage-2026-12-13").snapshot
        let duet = try XCTUnwrap(Meters.duet(s, set: .all, style: .left, now: now))
        XCTAssertEqual(duet.items.map(\.title), ["Duet", "24-hour"])
        XCTAssertEqual(duet.items.map(\.value), ["$498.46", "$69.74"])
        let max = try XCTUnwrap(Meters.plan(s, set: .all, style: .left, now: now))
        XCTAssertEqual(max.items.map(\.title), ["Weekly", "5-hour", "Fable weekly"])
        XCTAssertEqual(max.items.map(\.value), ["100%", "99%", "100%"])
        XCTAssertTrue(max.lines.isEmpty, "every limit is already showing")
        let c = Meters.codex(try codex("codex-ratelimits-busy"), set: .all, style: .used, now: now)
        XCTAssertEqual(c.items.map(\.title), ["Weekly", "5-hour"])
    }

    func testWarningLinesWhenAnotherLimitIsClose() throws {
        var s = try Fixture.usage("usage-2026-12-13").snapshot
        s.duet?.dailyRemaining = 15   // $60 of $75 used (80%)
        s.fiveHour?.percent = 92
        s.extraUsageEnabled = true    // usage credits on

        let duet = try XCTUnwrap(Meters.duet(s, set: .main, style: .used, now: now))
        XCTAssertEqual(duet.lines.map(\.text), ["24-hour: $60.00 used of $75, ends in 13h 39m"])
        XCTAssertEqual(duet.level, .warning)

        let max = try XCTUnwrap(Meters.plan(s, set: .main, style: .used, now: now))
        XCTAssertEqual(max.lines.first?.text, "5-hour session: 92% used, resets in 2h 10m")
        XCTAssertEqual(max.lines.first?.level, .critical)
        XCTAssertEqual(max.lines.last?.level, .critical, "usage credits being on is always shown")
        XCTAssertEqual(max.level, .critical)

        let c = Meters.codex(try codex("codex-ratelimits-busy"), set: .main, style: .used, now: now)
        XCTAssertEqual(c.items.map(\.title), ["Weekly"])
        XCTAssertEqual(c.warnings.first?.text.hasPrefix("5-hour: 82% used, resets in"), true)
    }

    func testDuetMeterGoesAwayWithoutDuetCredit() throws {
        var s = try Fixture.usage("usage-2026-12-13").snapshot
        s.duet = nil
        XCTAssertNil(Meters.duet(s, set: .main, style: .used, now: now))
        XCTAssertNotNil(Meters.plan(s, set: .main, style: .used, now: now))
    }

    func testMenuBarStyleKeepsNumbersForExistingUsers() {
        XCTAssertEqual(MenuBarStyle.starting(saved: nil, usedBefore: true), .numbers)
        XCTAssertEqual(MenuBarStyle.starting(saved: nil, usedBefore: false), .icon)
        XCTAssertEqual(MenuBarStyle.starting(saved: "icon", usedBefore: true), .icon)
        XCTAssertEqual(MenuBarStyle.starting(saved: "numbers", usedBefore: false), .numbers)
        XCTAssertEqual(MenuBarStyle.starting(saved: "unknown", usedBefore: true), .numbers)
    }
}
