import Foundation
import SQLite3

/// The numbers saved after each successful refresh. Numbers only: no names, emails or IDs.
public struct HistoryRecord: Equatable, Sendable {
    public var date: Date
    public var fiveHour: Double?
    public var fiveHourResets: Date?
    public var weekly: Double?
    public var weeklyResets: Date?
    public var duetLimit: Double?
    public var duetUsed: Double?
    public var duetResets: Date?
    public var dailyLimit: Double?
    public var dailyRemaining: Double?
    public var dailyResets: Date?
    /// Share of the weekly limit by product key (current week only).
    public var breakdown: [String: Double]
    public var creditsOn: Bool?

    public init(date: Date, fiveHour: Double? = nil, fiveHourResets: Date? = nil, weekly: Double? = nil,
                weeklyResets: Date? = nil, duetLimit: Double? = nil, duetUsed: Double? = nil, duetResets: Date? = nil,
                dailyLimit: Double? = nil, dailyRemaining: Double? = nil, dailyResets: Date? = nil,
                breakdown: [String: Double] = [:], creditsOn: Bool? = nil) {
        self.date = date
        self.fiveHour = fiveHour
        self.fiveHourResets = fiveHourResets
        self.weekly = weekly
        self.weeklyResets = weeklyResets
        self.duetLimit = duetLimit
        self.duetUsed = duetUsed
        self.duetResets = duetResets
        self.dailyLimit = dailyLimit
        self.dailyRemaining = dailyRemaining
        self.dailyResets = dailyResets
        self.breakdown = breakdown
        self.creditsOn = creditsOn
    }

    public init(snapshot s: UsageSnapshot, date: Date) {
        var bd: [String: Double] = [:]
        if case .current(let b) = s.breakdownStatus {
            for row in b.rows { if let p = row.percentOfLimit { bd[row.key] = p } }
        }
        let credits: Bool? = {
            switch s.creditsStatus {
            case .on: return true
            case .off: return false
            case .unknown: return nil
            }
        }()
        self.init(date: date,
                  fiveHour: s.fiveHour?.bestPercent, fiveHourResets: s.fiveHour?.resetsAt,
                  weekly: s.sevenDay?.bestPercent, weeklyResets: s.sevenDay?.resetsAt,
                  duetLimit: s.duet?.limit, duetUsed: s.duet?.weeklyUsed, duetResets: s.duet?.resetsAt,
                  dailyLimit: s.duet?.dailyLimit, dailyRemaining: s.duet?.dailyRemaining, dailyResets: s.duet?.dailyResetsAt,
                  breakdown: bd, creditsOn: credits)
    }
}

/// Codex numbers saved after each successful Codex refresh. Numbers only.
public struct CodexHistoryRecord: Equatable, Sendable {
    public var date: Date
    public var weekly: Double?
    public var weeklyResets: Date?
    public var fiveHour: Double?
    public var fiveHourResets: Date?
    public var credits: Double?

    public init(date: Date, weekly: Double? = nil, weeklyResets: Date? = nil, fiveHour: Double? = nil,
                fiveHourResets: Date? = nil, credits: Double? = nil) {
        self.date = date
        self.weekly = weekly
        self.weeklyResets = weeklyResets
        self.fiveHour = fiveHour
        self.fiveHourResets = fiveHourResets
        self.credits = credits
    }

    public init(codex c: CodexSnapshot, date: Date) {
        self.init(date: date, weekly: c.weekly?.used, weeklyResets: c.weekly?.resetsAt,
                  fiveHour: c.fiveHour?.used, fiveHourResets: c.fiveHour?.resetsAt, credits: c.credits?.balance)
    }
}

public enum HistoryError: Error {
    case open(String)
    case sql(String)
}

/// A small SQLite database in Application Support. Keeps 90 days.
public final class HistoryStore {
    public static let keepDays: Double = 90
    private var db: OpaquePointer?
    private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    public init(url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) != SQLITE_OK {
            let msg = db.map { String(cString: sqlite3_errmsg($0)) } ?? "unknown"
            sqlite3_close(db)
            db = nil
            throw HistoryError.open(msg)
        }
        try exec("""
        CREATE TABLE IF NOT EXISTS snapshots (
            ts REAL PRIMARY KEY,
            five_hour REAL, five_hour_resets REAL,
            weekly REAL, weekly_resets REAL,
            duet_limit REAL, duet_used REAL, duet_resets REAL,
            daily_limit REAL, daily_remaining REAL, daily_resets REAL,
            breakdown TEXT, credits_on INTEGER
        );
        CREATE TABLE IF NOT EXISTS codex_snapshots (
            ts REAL PRIMARY KEY,
            weekly REAL, weekly_resets REAL,
            five_hour REAL, five_hour_resets REAL,
            credits REAL
        );
        """)
    }

    deinit { sqlite3_close(db) }

    private func exec(_ sql: String) throws {
        var err: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(db, sql, nil, nil, &err) != SQLITE_OK {
            let msg = err.map { String(cString: $0) } ?? "unknown"
            sqlite3_free(err)
            throw HistoryError.sql(msg)
        }
    }

    public func insert(_ r: HistoryRecord) throws {
        let sql = """
        INSERT OR REPLACE INTO snapshots (ts, five_hour, five_hour_resets, weekly, weekly_resets, duet_limit, duet_used,
            duet_resets, daily_limit, daily_remaining, daily_resets, breakdown, credits_on)
        VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?);
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { throw HistoryError.sql(lastError) }
        defer { sqlite3_finalize(stmt) }
        let doubles: [Double?] = [r.date.timeIntervalSince1970, r.fiveHour, r.fiveHourResets?.timeIntervalSince1970,
                                  r.weekly, r.weeklyResets?.timeIntervalSince1970, r.duetLimit, r.duetUsed,
                                  r.duetResets?.timeIntervalSince1970, r.dailyLimit, r.dailyRemaining,
                                  r.dailyResets?.timeIntervalSince1970]
        for (i, v) in doubles.enumerated() {
            if let v { sqlite3_bind_double(stmt, Int32(i + 1), v) } else { sqlite3_bind_null(stmt, Int32(i + 1)) }
        }
        let bdJSON = (try? JSONSerialization.data(withJSONObject: r.breakdown, options: [.sortedKeys]))
            .map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        sqlite3_bind_text(stmt, 12, bdJSON, -1, transient)
        if let c = r.creditsOn { sqlite3_bind_int(stmt, 13, c ? 1 : 0) } else { sqlite3_bind_null(stmt, 13) }
        guard sqlite3_step(stmt) == SQLITE_DONE else { throw HistoryError.sql(lastError) }
    }

    public func records(since: Date) -> [HistoryRecord] {
        let sql = """
        SELECT ts, five_hour, five_hour_resets, weekly, weekly_resets, duet_limit, duet_used, duet_resets,
               daily_limit, daily_remaining, daily_resets, breakdown, credits_on
        FROM snapshots WHERE ts >= ? ORDER BY ts ASC;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_double(stmt, 1, since.timeIntervalSince1970)
        var out: [HistoryRecord] = []
        func d(_ i: Int32) -> Double? { sqlite3_column_type(stmt, i) == SQLITE_NULL ? nil : sqlite3_column_double(stmt, i) }
        func t(_ i: Int32) -> Date? { d(i).map { Date(timeIntervalSince1970: $0) } }
        while sqlite3_step(stmt) == SQLITE_ROW {
            var bd: [String: Double] = [:]
            if let c = sqlite3_column_text(stmt, 11),
               let obj = JSON.object(from: Data(String(cString: c).utf8)) {
                for (k, v) in obj { if let n = (v as? NSNumber)?.doubleValue { bd[k] = n } }
            }
            let credits: Bool? = sqlite3_column_type(stmt, 12) == SQLITE_NULL ? nil : sqlite3_column_int(stmt, 12) != 0
            out.append(HistoryRecord(date: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 0)),
                                     fiveHour: d(1), fiveHourResets: t(2), weekly: d(3), weeklyResets: t(4),
                                     duetLimit: d(5), duetUsed: d(6), duetResets: t(7),
                                     dailyLimit: d(8), dailyRemaining: d(9), dailyResets: t(10),
                                     breakdown: bd, creditsOn: credits))
        }
        return out
    }

    public func insertCodex(_ r: CodexHistoryRecord) throws {
        let sql = """
        INSERT OR REPLACE INTO codex_snapshots (ts, weekly, weekly_resets, five_hour, five_hour_resets, credits)
        VALUES (?,?,?,?,?,?);
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { throw HistoryError.sql(lastError) }
        defer { sqlite3_finalize(stmt) }
        let values: [Double?] = [r.date.timeIntervalSince1970, r.weekly, r.weeklyResets?.timeIntervalSince1970,
                                 r.fiveHour, r.fiveHourResets?.timeIntervalSince1970, r.credits]
        for (i, v) in values.enumerated() {
            if let v { sqlite3_bind_double(stmt, Int32(i + 1), v) } else { sqlite3_bind_null(stmt, Int32(i + 1)) }
        }
        guard sqlite3_step(stmt) == SQLITE_DONE else { throw HistoryError.sql(lastError) }
    }

    public func codexRecords(since: Date) -> [CodexHistoryRecord] {
        let sql = """
        SELECT ts, weekly, weekly_resets, five_hour, five_hour_resets, credits
        FROM codex_snapshots WHERE ts >= ? ORDER BY ts ASC;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_double(stmt, 1, since.timeIntervalSince1970)
        func d(_ i: Int32) -> Double? { sqlite3_column_type(stmt, i) == SQLITE_NULL ? nil : sqlite3_column_double(stmt, i) }
        func t(_ i: Int32) -> Date? { d(i).map { Date(timeIntervalSince1970: $0) } }
        var out: [CodexHistoryRecord] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            out.append(CodexHistoryRecord(date: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 0)),
                                          weekly: d(1), weeklyResets: t(2), fiveHour: d(3), fiveHourResets: t(4),
                                          credits: d(5)))
        }
        return out
    }

    public func prune(now: Date = Date()) throws {
        let cutoff = now.addingTimeInterval(-HistoryStore.keepDays * 86_400).timeIntervalSince1970
        try exec("DELETE FROM snapshots WHERE ts < \(cutoff); DELETE FROM codex_snapshots WHERE ts < \(cutoff);")
    }

    public func clear() throws {
        try exec("DELETE FROM snapshots; DELETE FROM codex_snapshots;")
        try? exec("VACUUM;")
    }

    /// Claude and Codex snapshots together.
    public func count() -> Int {
        var stmt: OpaquePointer?
        let sql = "SELECT (SELECT COUNT(*) FROM snapshots) + (SELECT COUNT(*) FROM codex_snapshots);"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return 0 }
        defer { sqlite3_finalize(stmt) }
        return sqlite3_step(stmt) == SQLITE_ROW ? Int(sqlite3_column_int64(stmt, 0)) : 0
    }

    private var lastError: String { db.map { String(cString: sqlite3_errmsg($0)) } ?? "no database" }
}
