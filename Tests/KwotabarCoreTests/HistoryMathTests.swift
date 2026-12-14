import XCTest
@testable import KwotabarCore

final class HistoryMathTests: XCTestCase {
    let oldWeekEnd = date("2026-12-13T14:00:00Z")   // Sun Dec 13, 6:00 AM Pacific
    let newWeekEnd = date("2026-12-20T14:00:00Z")

    func testPerDaySpendAcrossAWeeklyReset() {
        // Times are Pacific. Sat Dec 12: $400 -> $420. Weekly reset Sun 6 AM.
        // Sun Dec 13: $5 at 8 AM (since the reset), $12 at 6 PM.
        let points = [
            SeriesPoint(date: date("2026-12-12T09:00:00-08:00"), value: 400, windowEnd: oldWeekEnd),
            SeriesPoint(date: date("2026-12-12T21:00:00-08:00"), value: 420, windowEnd: oldWeekEnd),
            SeriesPoint(date: date("2026-12-13T08:00:00-08:00"), value: 5, windowEnd: newWeekEnd),
            SeriesPoint(date: date("2026-12-13T18:00:00-08:00"), value: 12, windowEnd: newWeekEnd),
        ]
        let days = DailyMath.perDayIncrease(points, calendar: pacific)
        XCTAssertEqual(days.count, 2)
        XCTAssertEqual(days[0].day, date("2026-12-12T00:00:00-08:00"))
        XCTAssertEqual(days[0].amount, 20, accuracy: 1e-9)
        XCTAssertEqual(days[1].day, date("2026-12-13T00:00:00-08:00"))
        XCTAssertEqual(days[1].amount, 12, accuracy: 1e-9)
    }

    func testResetDetectedByDropWhenWindowEndUnknown() {
        let points = [
            SeriesPoint(date: date("2026-12-12T20:00:00-08:00"), value: 300, windowEnd: nil),
            SeriesPoint(date: date("2026-12-13T09:00:00-08:00"), value: 7, windowEnd: nil),
        ]
        let days = DailyMath.perDayIncrease(points, calendar: pacific)
        XCTAssertEqual(days.map(\.amount), [0, 7])
    }

    func testSameWindowSmallDownwardWobbleIsNotAReset() {
        let points = [
            SeriesPoint(date: date("2026-12-14T09:00:00-08:00"), value: 50, windowEnd: newWeekEnd),
            SeriesPoint(date: date("2026-12-14T10:00:00-08:00"), value: 49.5, windowEnd: newWeekEnd.addingTimeInterval(0.4)),
            SeriesPoint(date: date("2026-12-14T11:00:00-08:00"), value: 60, windowEnd: newWeekEnd),
        ]
        let days = DailyMath.perDayIncrease(points, calendar: pacific)
        XCTAssertEqual(days.count, 1)
        XCTAssertEqual(days[0].amount, 10.5, accuracy: 1e-9)
    }

    func testDaysWithoutReadingsCountAsZeroForTheAverage() {
        let points = [
            SeriesPoint(date: date("2026-12-14T09:00:00-08:00"), value: 0, windowEnd: newWeekEnd),
            SeriesPoint(date: date("2026-12-14T20:00:00-08:00"), value: 30, windowEnd: newWeekEnd),
            SeriesPoint(date: date("2026-12-16T20:00:00-08:00"), value: 60, windowEnd: newWeekEnd),
        ]
        let days = DailyMath.perDayIncrease(points, calendar: pacific)
        XCTAssertEqual(days.map(\.amount), [30, 0, 30])
        let t = DailyMath.typicalDay(days, activeThreshold: 0.01)!
        XCTAssertEqual(t.averagePerDay, 20, accuracy: 1e-9)
        XCTAssertEqual(t.averagePerActiveDay!, 30, accuracy: 1e-9)
        XCTAssertEqual(t.activeDays, 2)
    }

    func testProjection() {
        let now = date("2026-12-16T14:00:00Z") // 3 days into the week, 4 days left
        let typical = TypicalDay(averagePerDay: 20, averagePerActiveDay: 30, days: 7, activeDays: 5)
        XCTAssertEqual(DailyMath.projectAtWindowEnd(current: 60, windowEnd: newWeekEnd, now: now, typical: typical)!, 140, accuracy: 1e-9)
        // No history: this week's pace ($60 in 3 days -> $20/day).
        XCTAssertEqual(DailyMath.projectAtWindowEnd(current: 60, windowEnd: newWeekEnd, now: now, typical: nil)!, 140, accuracy: 1e-9)
        // Too early in the week and no history: no guess.
        XCTAssertNil(DailyMath.projectAtWindowEnd(current: 1, windowEnd: newWeekEnd, now: date("2026-12-13T20:00:00Z"), typical: nil))
    }

    func testHistoryStoreRoundTripPruneAndClear() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("kwotabar-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try HistoryStore(url: dir.appendingPathComponent("history.sqlite"))
        let s = try Fixture.usage("usage-2026-12-12").snapshot
        let now = date("2026-12-13T12:00:00Z")
        try store.insert(HistoryRecord(snapshot: s, date: now))
        try store.insert(HistoryRecord(date: now.addingTimeInterval(-100 * 86_400), weekly: 5))
        XCTAssertEqual(store.count(), 2)

        let back = store.records(since: now.addingTimeInterval(-1))
        XCTAssertEqual(back.count, 1)
        XCTAssertEqual(back[0].weekly, 62.8)
        XCTAssertEqual(back[0].duetUsed, 0)
        XCTAssertEqual(back[0].breakdown["claude_code"], 59)
        XCTAssertEqual(back[0].creditsOn, false)
        XCTAssertEqual(back[0].weeklyResets!.timeIntervalSince1970, s.sevenDay!.resetsAt!.timeIntervalSince1970, accuracy: 0.001)
        XCTAssertNil(back[0].dailyResets)

        try store.prune(now: now)
        XCTAssertEqual(store.count(), 1)
        try store.clear()
        XCTAssertEqual(store.count(), 0)
    }
}
