import XCTest
@testable import KwotabarCore

final class ParsingTests: XCTestCase {
    // Dec 13 sample: after the weekly reset, Duet started.
    func testParsesDec13Fixture() throws {
        let r = try Fixture.usage("usage-2026-12-13")
        XCTAssertEqual(r.issues, [])
        let s = r.snapshot

        XCTAssertEqual(s.fiveHour?.displayPercent, 1)
        XCTAssertEqual(s.fiveHour?.precisePercent, 0.4)
        XCTAssertEqual(s.fiveHour?.resetsAt, date("2026-12-13T22:09:59.69+00:00"))
        XCTAssertEqual(s.sevenDay?.displayPercent, 0)
        XCTAssertEqual(s.scoped.map(\.name), ["Fable"])
        XCTAssertEqual(s.primaryScoped?.window.displayPercent, 0)

        let d = try XCTUnwrap(s.duet)
        XCTAssertEqual(d.sourceKey, "maple_sundial")
        XCTAssertEqual(d.limit, 500)
        XCTAssertEqual(try XCTUnwrap(d.weeklyUsed), 1.54331, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(d.weeklyRemaining), 498.45669, accuracy: 1e-9)
        XCTAssertEqual(Fmt.money(try XCTUnwrap(d.weeklyLeftForDisplay)), "$498.46")
        XCTAssertEqual(Fmt.money(try XCTUnwrap(d.weeklyUsed)), "$1.54")
        XCTAssertEqual(d.dailyLimit, 75)
        XCTAssertEqual(Fmt.money(try XCTUnwrap(d.dailyLeftForDisplay)), "$69.74")
        XCTAssertEqual(d.resetsAt, date("2026-12-20T14:00:00+00:00"))
        XCTAssertEqual(d.endsAt, date("2027-01-09T07:59:59+00:00"))
        XCTAssertTrue(d.isAvailable)
        XCTAssertNil(d.weeklyOverBy)

        // Weekly reset shows as Sunday 6:00 AM Pacific; the promotion ends Jan 8 Pacific.
        let la = TimeZone(identifier: "America/Los_Angeles")!
        XCTAssertEqual(plain(Fmt.weekdayTime(d.resetsAt!, timeZone: la, locale: usEnglish)), "Sun 6:00 AM")
        XCTAssertEqual(Fmt.monthDay(d.endsAt!, timeZone: la, locale: usEnglish), "Jan 8")
        // The weekly limit's reset (13:59:59.69 UTC) shows as 6:00 AM too.
        XCTAssertEqual(plain(Fmt.weekdayTime(s.sevenDay!.resetsAt!, timeZone: la, locale: usEnglish)), "Sun 6:00 AM")

        XCTAssertEqual(s.creditsStatus, .off)
        XCTAssertEqual(s.meter, Meter(showFrom: 70, warning: 75, critical: 90))
        XCTAssertEqual(s.breakdown?.rows.count, 5)
    }

    // Dec 12 sample: Duet not started, weekly 62.8%.
    func testParsesDec12Fixture() throws {
        let r = try Fixture.usage("usage-2026-12-12")
        XCTAssertEqual(r.issues, [])
        let s = r.snapshot
        XCTAssertEqual(s.sevenDay?.precisePercent, 62.8)
        XCTAssertEqual(s.sevenDay?.displayPercent, 63)
        let d = try XCTUnwrap(s.duet)
        XCTAssertEqual(d.weeklyUsed, 0)
        XCTAssertEqual(d.weeklyRemaining, 500)
        XCTAssertEqual(d.dailyRemaining, 75)
        XCTAssertNil(d.dailyResetsAt)
        XCTAssertEqual(d.started, false)
        XCTAssertEqual(d.dailyUsed, 0)
        XCTAssertEqual(d.dailyWindow(now: date("2026-12-12T20:00:00Z")), .notStarted)
        // Its breakdown is for the week that's still running.
        guard case .current(let b) = s.breakdownStatus else { return XCTFail("expected current breakdown") }
        XCTAssertEqual(b.rows.first?.displayName, "Claude Code")
    }

    func testDuetFoundUnderRenamedKey() throws {
        var root = try Fixture.object("usage-2026-12-13")
        let duet = root.removeValue(forKey: "maple_sundial")
        root["oak_lantern"] = duet
        let r = UsageParser.parse(root)
        XCTAssertEqual(r.snapshot.duet?.sourceKey, "oak_lantern")
        XCTAssertEqual(r.snapshot.duet?.limit, 500)
        XCTAssertFalse(r.issues.contains(.duetMissing))
    }

    func testMapleSundialPreferredOverOtherShapedObjects() throws {
        var root = try Fixture.object("usage-2026-12-13")
        root["aaa_other"] = ["limit_dollars": 10, "remaining_dollars": 5, "daily_limit_dollars": 1]
        XCTAssertEqual(UsageParser.parse(root).snapshot.duet?.sourceKey, "maple_sundial")
    }

    func testDuetMissing() throws {
        var root = try Fixture.object("usage-2026-12-13")
        root["maple_sundial"] = NSNull()
        let r = UsageParser.parse(root)
        XCTAssertNil(r.snapshot.duet)
        XCTAssertEqual(r.issues, [.duetMissing])
        // The rest still parses.
        XCTAssertEqual(r.snapshot.fiveHour?.displayPercent, 1)
        // Menu label never shows a fake $0.
        XCTAssertEqual(MenuLabel.text(.duetLeft, snapshot: r.snapshot, now: Date()), "—")
    }

    func testDailyWindowNotStartedVersusStarted() throws {
        let started = try XCTUnwrap(Fixture.usage("usage-2026-12-13").snapshot.duet)
        let now = date("2026-12-13T15:19:55Z")
        XCTAssertEqual(started.dailyWindow(now: now), .running(endsAt: date("2026-12-14T09:39:55.69+00:00")))
        // 18h 20m left at this moment.
        XCTAssertEqual(Fmt.countdown(to: started.dailyResetsAt!, now: now), "in 18h 20m")
        // Past its end: waiting for fresh numbers.
        XCTAssertEqual(started.dailyWindow(now: date("2026-12-14T10:00:00Z")), .resetting)

        let notStarted = try XCTUnwrap(Fixture.usage("usage-2026-12-12").snapshot.duet)
        XCTAssertEqual(notStarted.dailyWindow(now: now), .notStarted)

        // started=true but no daily_resets_at still means not started.
        var odd = started
        odd.dailyResetsAt = nil
        XCTAssertEqual(odd.dailyWindow(now: now), .notStarted)
    }

    func testDailyUsedCanBeLargerThanWeeklyUsed() throws {
        let d = try XCTUnwrap(Fixture.usage("usage-2026-12-13").snapshot.duet)
        let daily = try XCTUnwrap(d.dailyUsed)
        let weekly = try XCTUnwrap(d.weeklyUsed)
        XCTAssertEqual(daily, 75 - 69.739314, accuracy: 1e-9)
        XCTAssertEqual(Fmt.money(daily), "$5.26")
        XCTAssertEqual(Fmt.money(weekly), "$1.54")
        XCTAssertGreaterThan(daily, weekly)
        // The 24h figure is NOT used_dollars.
        XCTAssertNotEqual(daily, d.usedRaw)
    }

    func testOverLimit() {
        let root: JSONObject = ["maple_sundial": ["limit_dollars": 500, "used_dollars": 512.4, "remaining_dollars": -12.4,
                                                  "daily_limit_dollars": 75, "daily_remaining_dollars": -3.5,
                                                  "state": "exhausted", "available_again_at": "2026-12-20T14:00:00Z"],
                                "five_hour": ["utilization": 104]]
        let s = UsageParser.parse(root).snapshot
        let d = s.duet!
        XCTAssertEqual(d.weeklyLeftForDisplay, 0)
        XCTAssertEqual(d.weeklyOverBy!, 12.4, accuracy: 1e-9)
        XCTAssertGreaterThan(d.weeklyFraction!, 1)
        XCTAssertEqual(d.dailyLeftForDisplay, 0)
        XCTAssertEqual(d.dailyUsed!, 78.5, accuracy: 1e-9)
        XCTAssertFalse(d.isAvailable)
        XCTAssertEqual(d.availableAgainAt, date("2026-12-20T14:00:00Z"))
        XCTAssertEqual(s.meter.level(forPercentUsed: d.weeklyFraction! * 100), .critical)
        XCTAssertEqual(Fmt.percent(s.fiveHour!.displayPercent!), "104%")
    }

    func testEmptyOrMissingBreakdown() throws {
        var root = try Fixture.object("usage-2026-12-13")
        root["seven_day_breakdown"] = ["window_started_at": "2026-12-13T14:00:00+00:00", "rows": [Any]()]
        XCTAssertEqual(UsageParser.parse(root).snapshot.breakdownStatus, .empty)
        root.removeValue(forKey: "seven_day_breakdown")
        XCTAssertEqual(UsageParser.parse(root).snapshot.breakdownStatus, .empty)
        root["seven_day_breakdown"] = NSNull()
        XCTAssertEqual(UsageParser.parse(root).snapshot.breakdownStatus, .empty)
    }

    func testLastWeeksBreakdownRightAfterResetIsNotShownAsThisWeek() throws {
        // The Dec 13 sample still carries the Dec 6–13 rows after the reset.
        let s = try Fixture.usage("usage-2026-12-13").snapshot
        guard case .previousWeek = s.breakdownStatus else { return XCTFail("expected previous-week breakdown") }
        // And it is not saved to history as this week's.
        XCTAssertEqual(HistoryRecord(snapshot: s, date: Date()).breakdown, [:])
    }

    func testGarbageNeverCrashes() {
        XCTAssertNil(UsageParser.parse(Data("<html>nope</html>".utf8)))
        XCTAssertNil(UsageParser.parse(Data()))
        let weird: JSONObject = ["five_hour": "nope", "seven_day": ["utilization": "abc"], "limits": 7,
                                 "maple_sundial": ["limit_dollars": true, "remaining_dollars": NSNull()],
                                 "meter": ["warning": "x"], "extra_usage": 3]
        let r = UsageParser.parse(weird)
        XCTAssertNil(r.snapshot.fiveHour)
        XCTAssertNil(r.snapshot.sevenDay)
        XCTAssertEqual(r.snapshot.meter.warning, 75)
        XCTAssertNil(r.snapshot.duet?.limit)
        XCTAssertTrue(r.issues.contains(.planLimitsMissing))
    }

    func testFallsBackToLimitsArray() throws {
        var root = try Fixture.object("usage-2026-12-12")
        root.removeValue(forKey: "five_hour")
        root.removeValue(forKey: "seven_day")
        let s = UsageParser.parse(root).snapshot
        XCTAssertEqual(s.fiveHour?.displayPercent, 12)
        XCTAssertEqual(s.sevenDay?.precisePercent, 62.8)
    }

    func testUsageCreditsOn() throws {
        var root = try Fixture.object("usage-2026-12-13")
        root["extra_usage"] = ["is_enabled": true]
        XCTAssertEqual(UsageParser.parse(root).snapshot.creditsStatus, .on)
        root.removeValue(forKey: "extra_usage")
        root.removeValue(forKey: "spend")
        XCTAssertEqual(UsageParser.parse(root).snapshot.creditsStatus, .unknown)
    }

    func testDateParsingVariants() {
        let base = Date(timeIntervalSince1970: 1_797_775_200) // 2026-12-20T14:00:00Z
        XCTAssertEqual(ISODate.parse("2026-12-20T14:00:00+00:00"), base)
        XCTAssertEqual(ISODate.parse("2026-12-20T14:00:00Z"), base)
        XCTAssertEqual(ISODate.parse("2026-12-20T06:00:00-08:00"), base)
        XCTAssertEqual(ISODate.parse("2026-12-20T13:59:59.69+00:00")!.timeIntervalSince1970, 1_797_775_199.69, accuracy: 0.001)
        XCTAssertEqual(ISODate.parse("2026-12-20T13:59:59.123456Z")!.timeIntervalSince1970, 1_797_775_199.123456, accuracy: 0.000_01)
        XCTAssertNil(ISODate.parse("tomorrow"))
        XCTAssertNil(ISODate.parse(""))
    }
}
