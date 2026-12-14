import Foundation
import XCTest
@testable import KwotabarCore

final class PlanTests: XCTestCase {
    func testPlanDetection() {
        XCTAssertEqual(ClaudePlan.detect(capabilities: ["chat", "claude_max"], rateLimitTier: nil, ravenType: nil), .max)
        XCTAssertEqual(ClaudePlan.detect(capabilities: ["chat"], rateLimitTier: "default_claude_max_20x", ravenType: nil), .max)
        XCTAssertEqual(ClaudePlan.detect(capabilities: ["chat", "claude_pro"], rateLimitTier: "default_claude_pro", ravenType: nil), .pro)
        XCTAssertEqual(ClaudePlan.detect(capabilities: ["chat", "raven"], rateLimitTier: nil, ravenType: "team"), .team)
        XCTAssertEqual(ClaudePlan.detect(capabilities: ["chat", "raven"], rateLimitTier: nil, ravenType: "enterprise"), .enterprise)
        XCTAssertEqual(ClaudePlan.detect(capabilities: ["chat"], rateLimitTier: nil, ravenType: nil), .free)
        XCTAssertNil(ClaudePlan.detect(capabilities: ["api"], rateLimitTier: nil, ravenType: nil), "an API organization has no chat plan")

        XCTAssertEqual(ClaudePlan.detail(.max, rateLimitTier: "default_claude_max_20x"), "Max 20x")
        XCTAssertEqual(ClaudePlan.detail(.max, rateLimitTier: "default_claude_max_5x"), "Max 5x")
        XCTAssertEqual(ClaudePlan.detail(.pro, rateLimitTier: nil), "Pro")
        XCTAssertNil(ClaudePlan.detail(nil, rateLimitTier: "x"))
    }

    func testOrganizationsCarryThePlan() throws {
        let orgs = try XCTUnwrap(OrganizationParser.parse(try Fixture.data("organizations")))
        XCTAssertEqual(orgs.map(\.plan), [nil, .max])
        let json = Data(#"[{"uuid":"a","name":"Team","capabilities":["chat","raven"],"raven_type":"team","rate_limit_tier":"default_raven"}]"#.utf8)
        XCTAssertEqual(OrganizationParser.parse(json)?.first?.plan, .team)
    }

    func testPlanMeterIsNamedAfterThePlan() throws {
        let s = try Fixture.usage("usage-2026-12-13").snapshot
        let now = date("2026-12-13T19:59:59Z")
        let max = try XCTUnwrap(Meters.plan(s, plan: .max, set: .main, style: .used, now: now))
        XCTAssertEqual(max.title, "Claude Max plan")
        XCTAssertEqual(max.center, "Max")
        let unknown = try XCTUnwrap(Meters.plan(s, set: .main, style: .used, now: now))
        XCTAssertEqual(unknown.title, "Claude plan")
        XCTAssertEqual(MeterSet.main.title, "Main")
    }
}

final class PaceTests: XCTestCase {
    let week: TimeInterval = 7 * 86_400
    let now = date("2026-12-16T12:00:00Z")

    private func pace(used: Double, daysLeft: Double, length: TimeInterval? = nil) -> Pace? {
        Pace.evaluate(usedFraction: used, resetsAt: now.addingTimeInterval(daysLeft * 86_400),
                      windowLength: length ?? week, now: now)
    }

    func testStatuses() throws {
        // Halfway through the week.
        XCTAssertEqual(pace(used: 0.20, daysLeft: 3.5)?.status, .plenty)
        XCTAssertEqual(pace(used: 0.50, daysLeft: 3.5)?.status, .onTrack)
        XCTAssertEqual(pace(used: 0.53, daysLeft: 3.5)?.status, .onTrack)
        if case .runsOut(let end)? = pace(used: 0.70, daysLeft: 3.5)?.status {
            // 70% in 3.5 days: the last 30% lasts 1.5 days.
            XCTAssertEqual(end.timeIntervalSince(now), 1.5 * 86_400, accuracy: 60)
        } else { XCTFail("70% halfway through should run out") }
        XCTAssertEqual(pace(used: 1, daysLeft: 1)?.status, .reached)
        // Ahead, but only just enough to still last.
        XCTAssertEqual(pace(used: 0.57, daysLeft: 3.5)?.status, .ahead)
        // Early in the week, a little use isn't a warning.
        XCTAssertEqual(pace(used: 0.08, daysLeft: 6.6)?.status, .plenty)
        XCTAssertEqual(pace(used: 0.18, daysLeft: 6.6)?.status, .onTrack)
        // A little ahead of even, which usually still lasts.
        XCTAssertEqual(pace(used: 0.58, daysLeft: 3.5)?.status, .ahead)
        XCTAssertNil(pace(used: 0.5, daysLeft: -1), "no pace once the reset has passed")
        XCTAssertNil(Pace.evaluate(usedFraction: 0.5, resetsAt: nil, windowLength: week, now: now))
    }

    func testMarkerFollowsTheAmountStyle() throws {
        let p = try XCTUnwrap(pace(used: 0.2, daysLeft: 5.25))
        XCTAssertEqual(p.elapsed, 0.25, accuracy: 0.001)
        XCTAssertEqual(p.marker(.used), 0.25, accuracy: 0.001)
        XCTAssertEqual(p.marker(.left), 0.75, accuracy: 0.001)
    }

    func testPlainWords() throws {
        XCTAssertEqual(pace(used: 0.2, daysLeft: 3.5)?.text(now: now, calendar: pacific), "On track. Plenty left for the week.")
        XCTAssertEqual(pace(used: 0.5, daysLeft: 3.5)?.text(now: now, calendar: pacific), "On track. Should last until it resets.")
        XCTAssertEqual(pace(used: 0.57, daysLeft: 3.5)?.text(now: now, calendar: pacific),
                       "A little ahead of pace, but it should last until it resets.")
        let session = pace(used: 0.1, daysLeft: 2.5 / 24, length: 5 * 3_600)
        XCTAssertEqual(session?.text(now: now, calendar: pacific), "On track. Plenty left for the session.")
        let text = try XCTUnwrap(pace(used: 0.70, daysLeft: 3.5)?.text(now: now, calendar: pacific))
        // 12:00 UTC is Wednesday 4 AM in California; 1.5 days later is Thursday around 4 PM.
        XCTAssertEqual(plain(text), "Ahead of pace. At this rate you'll run out tomorrow around 4 PM.")
        // 45% used two days into the week: the other 55% lasts about 2.4 more days, so Friday afternoon.
        let fast = try XCTUnwrap(pace(used: 0.45, daysLeft: 5)?.text(now: now, calendar: pacific))
        XCTAssertEqual(plain(fast), "Ahead of pace. At this rate you'll run out Friday around 3 PM.")
    }

    func testApproximateTimes() {
        let cal = pacific
        let n = date("2026-12-16T18:00:00Z")  // Wednesday 10 AM in California
        XCTAssertEqual(Fmt.approximately(n.addingTimeInterval(22 * 60), now: n, calendar: cal, locale: usEnglish), "in about 20 minutes")
        XCTAssertEqual(Fmt.approximately(n.addingTimeInterval(70 * 60), now: n, calendar: cal, locale: usEnglish), "in about an hour")
        XCTAssertEqual(Fmt.approximately(n.addingTimeInterval(2.4 * 3_600), now: n, calendar: cal, locale: usEnglish), "in about 2 hours")
        XCTAssertEqual(plain(Fmt.approximately(n.addingTimeInterval(5 * 3_600), now: n, calendar: cal, locale: usEnglish)), "around 3 PM today")
        XCTAssertEqual(plain(Fmt.approximately(n.addingTimeInterval(23 * 3_600), now: n, calendar: cal, locale: usEnglish)), "tomorrow around 9 AM")
        XCTAssertEqual(plain(Fmt.approximately(n.addingTimeInterval(53 * 3_600), now: n, calendar: cal, locale: usEnglish)), "Friday around 3 PM")
    }

    func testMetersCarryThePace() throws {
        var s = try Fixture.usage("usage-2026-12-13").snapshot
        let now = date("2026-12-13T19:59:59Z")
        let calm = try XCTUnwrap(Meters.plan(s, set: .main, style: .used, now: now)?.items.first)
        XCTAssertNotNil(calm.pace)
        XCTAssertNotNil(calm.marker)
        XCTAssertEqual(calm.paceText?.hasPrefix("On track"), true)

        // A busy 5-hour session turns its line amber and says when it would run out.
        s.fiveHour?.percent = 70
        s.fiveHour?.precisePercent = 70
        let busy = try XCTUnwrap(Meters.plan(s, set: .main, style: .used, now: now))
        let line = try XCTUnwrap(busy.lines.first)
        XCTAssertTrue(line.text.hasPrefix("5-hour session: 70% used. At this rate it runs out in about"), line.text)
        XCTAssertTrue(line.text.hasSuffix("(resets in 2h 10m)"), line.text)
        XCTAssertEqual(line.level, .warning)
    }
}

final class CoachTests: XCTestCase {
    private func meter(_ key: String = "planWeekly", used: Double, resetsIn hours: Double, now: Date) -> CoachMeter {
        CoachMeter(key: key, name: "your Claude Max weekly limit", usedFraction: used,
                   resetsAt: now.addingTimeInterval(hours * 3_600), leftText: Fmt.percent((1 - used) * 100))
    }

    func testReminderBeforeAResetWithLotsLeft() throws {
        // Saturday 6 PM in California; the limit resets Sunday 6 AM.
        let now = date("2026-12-20T02:00:00Z")
        var state = AlertState()
        let m = meter(used: 0.42, resetsIn: 12, now: now)
        let alert = try XCTUnwrap(Coach.reminder([m], leftAtLeast: 0.5, now: now, state: &state, isEnabled: { _ in true }, calendar: pacific))
        XCTAssertEqual(alert.title, "Make the most of your plan")
        XCTAssertEqual(plain(alert.body), "Your Claude Max weekly limit resets tomorrow at 6 AM, and you still have 58% left.")
        // Only once per week.
        XCTAssertNil(Coach.reminder([m], leftAtLeast: 0.5, now: now.addingTimeInterval(3_600), state: &state,
                                    isEnabled: { _ in true }, calendar: pacific))
        // Next week, again.
        var later = m
        later.resetsAt = m.resetsAt.addingTimeInterval(7 * 86_400)
        XCTAssertNotNil(Coach.reminder([later], leftAtLeast: 0.5, now: now.addingTimeInterval(7 * 86_400), state: &state,
                                       isEnabled: { _ in true }, calendar: pacific))
    }

    func testNoReminderWhenItDoesNotApply() {
        let evening = date("2026-12-20T02:00:00Z")   // 6 PM
        let night = date("2026-12-20T07:00:00Z")     // 11 PM
        var state = AlertState()
        let ok: (AlertID) -> Bool = { _ in true }
        XCTAssertNil(Coach.reminder([meter(used: 0.7, resetsIn: 12, now: evening)], leftAtLeast: 0.5, now: evening,
                                    state: &state, isEnabled: ok, calendar: pacific), "only 30% left")
        XCTAssertNil(Coach.reminder([meter(used: 0.2, resetsIn: 40, now: evening)], leftAtLeast: 0.5, now: evening,
                                    state: &state, isEnabled: ok, calendar: pacific), "reset too far away")
        XCTAssertNil(Coach.reminder([meter(used: 0.2, resetsIn: 1, now: evening)], leftAtLeast: 0.5, now: evening,
                                    state: &state, isEnabled: ok, calendar: pacific), "too late to use it")
        XCTAssertNil(Coach.reminder([meter(used: 0.2, resetsIn: 7, now: night)], leftAtLeast: 0.5, now: night,
                                    state: &state, isEnabled: ok, calendar: pacific), "not at night")
        XCTAssertNil(Coach.reminder([meter(used: 0.2, resetsIn: 12, now: evening)], leftAtLeast: 0.5, now: evening,
                                    state: &state, isEnabled: { $0 != .planReminder }, calendar: pacific), "turned off")
    }

    func testPaceWarningOncePerWeek() throws {
        let now = date("2026-12-16T20:00:00Z")
        var state = AlertState()
        // 70% used halfway through the week.
        let m = meter(used: 0.7, resetsIn: 84, now: now)
        let alert = try XCTUnwrap(Coach.paceWarning([m], now: now, state: &state, isEnabled: { _ in true }, calendar: pacific))
        XCTAssertEqual(alert.title, "On pace to run out early")
        XCTAssertTrue(plain(alert.body).hasPrefix("At this rate you'll run out of your Claude Max weekly limit Friday around"), alert.body)
        XCTAssertNil(Coach.paceWarning([m], now: now.addingTimeInterval(3_600), state: &state, isEnabled: { _ in true }, calendar: pacific))
        // Not in the first day of the week, even when it looks fast.
        var fresh = AlertState()
        XCTAssertNil(Coach.paceWarning([meter(used: 0.4, resetsIn: 150, now: now)], now: now, state: &fresh,
                                       isEnabled: { _ in true }, calendar: pacific))
    }

    func testWeeklyRecap() throws {
        // Sunday 7:30 PM in California.
        let now = date("2026-12-21T03:30:00Z")
        let reset = date("2026-12-20T14:00:00Z")  // this morning; the week before ended then
        var claude: [HistoryRecord] = []
        var codex: [CodexHistoryRecord] = []
        var t = now.addingTimeInterval(-7 * 86_400)
        var weekly = 0.0, duet = 0.0, cw = 0.0
        while t <= now {
            let busy = pacific.component(.weekday, from: t) == 3   // Tuesdays are busy
            weekly += busy ? 1.0 : 0.3
            duet += 1
            cw += 0.2
            if t > reset && weekly > 20 { weekly = 1; duet = 0; cw = 0 }
            claude.append(HistoryRecord(date: t, weekly: min(weekly, 100), weeklyResets: t < reset ? reset : reset.addingTimeInterval(7 * 86_400),
                                        duetLimit: 500, duetUsed: duet, duetResets: t < reset ? reset : reset.addingTimeInterval(7 * 86_400)))
            codex.append(CodexHistoryRecord(date: t, weekly: cw, weeklyResets: t < reset ? reset : reset.addingTimeInterval(7 * 86_400)))
            t = t.addingTimeInterval(3_600)
        }
        var state = AlertState()
        let alert = try XCTUnwrap(Coach.recap(weekday: 1, now: now, plan: .max, duetActive: true, claudeHistory: claude,
                                              codexHistory: codex, state: &state, isEnabled: { _ in true }, calendar: pacific))
        XCTAssertEqual(alert.title, "Your week")
        XCTAssertTrue(alert.body.hasPrefix("Claude Max: "), alert.body)
        XCTAssertTrue(alert.body.contains("busiest day Tuesday"), alert.body)
        XCTAssertTrue(alert.body.contains("Duet: $"), alert.body)
        XCTAssertTrue(alert.body.contains("Codex: "), alert.body)
        XCTAssertTrue(alert.body.hasSuffix("Everything lasted the whole week."), alert.body)
        // Once a week.
        XCTAssertNil(Coach.recap(weekday: 1, now: now.addingTimeInterval(1_800), plan: .max, duetActive: true, claudeHistory: claude,
                                 codexHistory: codex, state: &state, isEnabled: { _ in true }, calendar: pacific))
        // Not on another day, or before 7 PM.
        var other = AlertState()
        XCTAssertNil(Coach.recap(weekday: 2, now: now, plan: .max, duetActive: true, claudeHistory: claude, codexHistory: codex,
                                 state: &other, isEnabled: { _ in true }, calendar: pacific))
        XCTAssertNil(Coach.recap(weekday: 1, now: now.addingTimeInterval(-3 * 3_600), plan: .max, duetActive: true,
                                 claudeHistory: claude, codexHistory: codex, state: &other, isEnabled: { _ in true }, calendar: pacific))
        // Not without enough numbers.
        XCTAssertNil(Coach.recapText(now: now, plan: .max, duetActive: true, claudeHistory: Array(claude.suffix(3)),
                                     codexHistory: [], calendar: pacific))
    }

    func testCoachMetersFromTheNumbers() throws {
        let s = try Fixture.usage("usage-2026-12-13").snapshot
        let meters = CoachMeter.from(claude: s, plan: .max, duetActive: true, codex: nil)
        XCTAssertEqual(meters.map(\.key), ["planWeekly", "duetWeekly"])
        XCTAssertEqual(meters.first?.name, "your Claude Max weekly limit")
        XCTAssertEqual(CoachMeter.from(claude: s, plan: nil, duetActive: false, codex: nil).map(\.key), ["planWeekly"])
    }
}

final class VersionTests: XCTestCase {
    func testVersionComparison() {
        XCTAssertTrue(AppVersion.isNewer("v1.1", than: "1.0"))
        XCTAssertTrue(AppVersion.isNewer("1.10", than: "1.9"))
        XCTAssertTrue(AppVersion.isNewer("2.0.0", than: "1.9.9"))
        XCTAssertFalse(AppVersion.isNewer("v1.0", than: "1.0"))
        XCTAssertFalse(AppVersion.isNewer("1.0.0", than: "1.0"))
        XCTAssertFalse(AppVersion.isNewer("0.9", than: "1.0"))
        XCTAssertFalse(AppVersion.isNewer("", than: "1.0"))
        XCTAssertEqual(AppVersion.clean("v1.2"), "1.2")
    }
}
