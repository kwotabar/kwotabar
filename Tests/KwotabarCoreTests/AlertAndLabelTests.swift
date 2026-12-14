import XCTest
@testable import KwotabarCore

final class AlertAndLabelTests: XCTestCase {
    func duetSnapshot(used: Double, resets: String = "2026-12-20T14:00:00Z") -> UsageSnapshot {
        UsageSnapshot(duet: DuetCredit(sourceKey: "maple_sundial", limit: 500, usedRaw: used, remainingRaw: 500 - used,
                                       dailyLimit: 75, dailyRemaining: 75, resetsAt: date(resets)))
    }

    func run(_ s: UsageSnapshot?, _ state: inout AlertState, now: String = "2026-12-15T12:00:00Z",
             signedOut: Bool = false, enabled: Set<AlertID> = Set(AlertID.allCases)) -> [AlertID] {
        AlertEngine.evaluate(AlertInput(snapshot: s, signedOut: signedOut, formatProblem: false,
                                        promotionEndsAt: date("2027-01-09T07:59:59Z"), now: date(now)),
                             state: &state, isEnabled: { enabled.contains($0) }, calendar: pacific).map(\.id)
    }

    func testEachThresholdFiresOncePerWindow() {
        var st = AlertState()
        XCTAssertEqual(run(duetSnapshot(used: 100), &st), [])
        XCTAssertEqual(run(duetSnapshot(used: 260), &st), [.duet50])
        XCTAssertEqual(run(duetSnapshot(used: 270), &st), [])
        // Jumping past two thresholds sends one alert for the highest.
        XCTAssertEqual(run(duetSnapshot(used: 460), &st), [.duet90])
        XCTAssertEqual(run(duetSnapshot(used: 500), &st), [.duet100])
        XCTAssertEqual(run(duetSnapshot(used: 500), &st), [])
        // New week: re-armed.
        XCTAssertEqual(run(duetSnapshot(used: 2, resets: "2026-12-27T14:00:00Z"), &st), [])
        XCTAssertEqual(run(duetSnapshot(used: 300, resets: "2026-12-27T14:00:00Z"), &st), [.duet50])
    }

    func testDisabledAlertsDontFire() {
        var st = AlertState()
        XCTAssertEqual(run(duetSnapshot(used: 460), &st, enabled: [.duet50]), [.duet50])
        XCTAssertEqual(run(duetSnapshot(used: 470), &st, enabled: []), [])
    }

    func testSignedOutFiresOnceUntilSignedBackIn() {
        var st = AlertState()
        XCTAssertEqual(run(nil, &st, signedOut: true), [.signedOut])
        XCTAssertEqual(run(nil, &st, signedOut: true), [])
        _ = run(duetSnapshot(used: 1), &st)
        XCTAssertEqual(run(nil, &st, signedOut: true), [.signedOut])
    }

    func testPromotionEndingAndEnded() {
        var st = AlertState()
        XCTAssertEqual(run(nil, &st, now: "2027-01-07T16:59:00Z"), [])            // Jan 7, 8:59 AM Pacific
        XCTAssertEqual(run(nil, &st, now: "2027-01-07T17:00:00Z"), [.promoEnding]) // Jan 7, 9:00 AM Pacific
        XCTAssertEqual(run(nil, &st, now: "2027-01-08T12:00:00Z"), [])
        XCTAssertEqual(run(nil, &st, now: "2027-01-09T08:00:00Z"), [.promoEnded])
        XCTAssertEqual(run(nil, &st, now: "2027-01-10T08:00:00Z"), [])
    }

    func testUsageCreditsTurnedOn() {
        var st = AlertState()
        var s = duetSnapshot(used: 1)
        s.extraUsageEnabled = false
        XCTAssertEqual(run(s, &st), [])
        s.extraUsageEnabled = true
        XCTAssertEqual(run(s, &st), [.creditsOn])
        XCTAssertEqual(run(s, &st), [])
    }

    func testMenuLabels() throws {
        let s = try Fixture.usage("usage-2026-12-13").snapshot
        let now = date("2026-12-13T16:00:00Z")
        XCTAssertEqual(MenuLabel.text(.duetLeft, snapshot: s, now: now), "$498.46")
        XCTAssertEqual(MenuLabel.text(.fiveHour, snapshot: s, now: now), "5h 1%")
        XCTAssertEqual(MenuLabel.text(.weekly, snapshot: s, now: now), "Wk 0%")
        // 24h window is 7% used, the most of anything.
        XCTAssertEqual(MenuLabel.text(.mostUrgent, snapshot: s, now: now), "24h $69.74")

        let dec12 = try Fixture.usage("usage-2026-12-12").snapshot
        XCTAssertEqual(MenuLabel.text(.mostUrgent, snapshot: dec12, now: date("2026-12-12T20:00:00Z")), "Wk 63%")
    }

    func testDurations() {
        XCTAssertEqual(Fmt.duration(30), "under 1m")
        XCTAssertEqual(Fmt.duration(12 * 60), "12m")
        XCTAssertEqual(Fmt.duration(18 * 3600 + 20 * 60 + 5), "18h 20m")
        XCTAssertEqual(Fmt.duration(6 * 86_400 + 20 * 3600 + 59 * 60), "6d 20h")
    }
}

final class AmountStyleTests: XCTestCase {
    func testUsedIsTheMirrorOfLeft() throws {
        let d = try XCTUnwrap(Fixture.usage("usage-2026-12-13").snapshot.duet)
        XCTAssertEqual(Fmt.money(try XCTUnwrap(d.weeklyAmount(.left))), "$498.46")
        XCTAssertEqual(Fmt.money(try XCTUnwrap(d.weeklyAmount(.used))), "$1.54")
        XCTAssertEqual(Fmt.money(try XCTUnwrap(d.dailyAmount(.left))), "$69.74")
        XCTAssertEqual(Fmt.money(try XCTUnwrap(d.dailyAmount(.used))), "$5.26")
        // Left empties, used fills: the two always add up to a full ring.
        let left = try XCTUnwrap(d.weeklyFill(.left)), used = try XCTUnwrap(d.weeklyFill(.used))
        XCTAssertEqual(left + used, 1, accuracy: 1e-9)
        XCTAssertEqual(used, 1.54331 / 500, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(d.dailyFill(.used)), 5.260686 / 75, accuracy: 1e-9)
    }

    func testOverLimitUsedKeepsCountingWhileLeftStopsAtZero() {
        let d = DuetCredit(sourceKey: "maple_sundial", limit: 500, usedRaw: 512.4, remainingRaw: -12.4,
                           dailyLimit: 75, dailyRemaining: -3.5)
        XCTAssertEqual(d.weeklyAmount(.left), 0)
        XCTAssertEqual(d.weeklyAmount(.used)!, 512.4, accuracy: 1e-9)
        XCTAssertEqual(d.weeklyFill(.used), 1)
        XCTAssertEqual(d.weeklyFill(.left), 0)
        XCTAssertEqual(d.dailyAmount(.left), 0)
        XCTAssertEqual(d.dailyAmount(.used)!, 78.5, accuracy: 1e-9)
    }

    func testNotStartedDayShowsNothingUsed() throws {
        let d = try XCTUnwrap(Fixture.usage("usage-2026-12-12").snapshot.duet)
        XCTAssertEqual(d.dailyAmount(.used), 0)
        XCTAssertEqual(d.dailyAmount(.left), 75)
        XCTAssertEqual(d.weeklyFill(.used), 0)
        XCTAssertEqual(d.weeklyFill(.left), 1)
    }

    func testMenuLabelsInUsedStyle() throws {
        let s = try Fixture.usage("usage-2026-12-13").snapshot
        let now = date("2026-12-13T16:00:00Z")
        XCTAssertEqual(MenuLabel.text(.duetLeft, snapshot: s, now: now, style: .used), "$1.54")
        XCTAssertEqual(MenuLabel.text(.mostUrgent, snapshot: s, now: now, style: .used), "24h $5.26")
        // Percent labels don't change.
        XCTAssertEqual(MenuLabel.text(.fiveHour, snapshot: s, now: now, style: .used), "5h 1%")
    }
}
