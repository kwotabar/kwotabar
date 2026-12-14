import Foundation
import XCTest
@testable import KwotabarCore

final class CodexTests: XCTestCase {
    private func outcome(_ name: String) throws -> CodexOutcome {
        let reply = try XCTUnwrap(CodexRPC.reply(to: 2, line: try Fixture.data(name)))
        return CodexRPC.outcome(reply)
    }

    private func snapshot(_ name: String) throws -> CodexSnapshot {
        guard case .ok(let s) = try outcome(name) else { XCTFail("expected numbers from \(name)"); throw CancellationError() }
        return s
    }

    func testRealAnswerFromDecember13() throws {
        let s = try snapshot("codex-ratelimits-2026-12-13")
        XCTAssertEqual(s.planName, "Pro Lite")
        let weekly = try XCTUnwrap(s.weekly)
        XCTAssertEqual(weekly.used, 1)
        XCTAssertEqual(weekly.durationMinutes, 10_080)
        XCTAssertEqual(weekly.resetsAt, Date(timeIntervalSince1970: 1_797_654_111))
        XCTAssertEqual(plain(Fmt.weekdayTime(weekly.resetsAt!, timeZone: pacific.timeZone, locale: usEnglish)), "Fri 8:21 PM")
        XCTAssertNil(s.fiveHour, "no 5-hour window in this answer")
        XCTAssertEqual(s.credits?.balance ?? 0, 102.458578, accuracy: 0.000001)
        XCTAssertEqual(Fmt.number(s.credits!.balance!), "102.46")
        XCTAssertEqual(s.freeResetCount, 1)
        XCTAssertEqual(s.nextFreeResetExpiry, Date(timeIntervalSince1970: 1_798_266_536))
        XCTAssertEqual(s.usageAllowed, true)
        XCTAssertFalse(s.limitReached)
        XCTAssertTrue(s.others.isEmpty)
        XCTAssertEqual(s.menuText(.left), "99%")
        XCTAssertEqual(s.menuText(.used), "1%")
    }

    func testBusyWeekWithFiveHourWindowAndExtraModel() throws {
        let s = try snapshot("codex-ratelimits-busy")
        XCTAssertEqual(s.planName, "Plus")
        XCTAssertEqual(s.fiveHour?.used, 82)
        XCTAssertEqual(s.weekly?.used, 46)
        XCTAssertEqual(s.windows.map(\.name), ["Weekly", "5-hour"])
        XCTAssertEqual(s.mostUsed?.kind, .fiveHour, "the ring follows whichever limit is closest")
        XCTAssertEqual(s.menuText(.left), "18%")
        XCTAssertEqual(s.others.map(\.displayName), ["GPT-5.3-Codex-Spark"])
        XCTAssertEqual(s.credits?.balance, 0)
        XCTAssertEqual(s.freeResetCount, 0)
        XCTAssertNil(s.nextFreeResetExpiry)
        let w = try XCTUnwrap(s.fiveHour)
        XCTAssertEqual(w.fill(.left), 0.18, accuracy: 0.0001)
        XCTAssertEqual(w.fill(.used), 0.82, accuracy: 0.0001)
    }

    func testSignedOutAndOtherErrors() {
        let signedOut = Data(#"{"error":{"code":-32600,"message":"codex account authentication required to read rate limits"},"id":2}"#.utf8)
        XCTAssertEqual(CodexRPC.reply(to: 2, line: signedOut).map(CodexRPC.outcome), .signedOut)

        let other = Data(#"{"error":{"code":-32603,"message":"backend unavailable"},"id":2}"#.utf8)
        XCTAssertEqual(CodexRPC.reply(to: 2, line: other).map(CodexRPC.outcome), .failed("Codex said: backend unavailable"))

        let strange = Data(#"{"id":2,"result":{"something":"else"}}"#.utf8)
        XCTAssertEqual(CodexRPC.reply(to: 2, line: strange).map(CodexRPC.outcome), .unreadable)
    }

    func testIgnoresNoticesAndOtherReplies() {
        let notice = Data(#"{"method":"remoteControl/status/changed","params":{"status":"disabled"}}"#.utf8)
        XCTAssertNil(CodexRPC.reply(to: 2, line: notice))
        XCTAssertNil(CodexRPC.reply(to: 2, line: Data(#"{"id":1,"result":{}}"#.utf8)))
        XCTAssertNil(CodexRPC.reply(to: 2, line: Data("not json".utf8)))
    }

    /// The app can only ever send read-only requests to Codex.
    func testOnlyReadOnlyRequestsCanBeSent() throws {
        XCTAssertEqual(CodexRPC.allowedMethods, ["initialize", "initialized", "account/rateLimits/read"])
        for risky in ["account/rateLimitResetCredit/consume", "account/logout", "account/login/start",
                      "account/sendAddCreditsNudgeEmail", "thread/start", "turn/start"] {
            XCTAssertThrowsError(try CodexRPC.message(id: 9, method: risky), risky)
        }
        let line = try CodexRPC.message(id: 2, method: "account/rateLimits/read")
        XCTAssertEqual(line.last, 0x0A)
        let o = try XCTUnwrap(JSON.object(from: line.dropLast()))
        XCTAssertEqual(o.str("method"), "account/rateLimits/read")
        XCTAssertEqual(o.num("id"), 2)
        let hello = try XCTUnwrap(JSON.object(from: try CodexRPC.initialize(id: 1, version: "1.0").dropLast()))
        XCTAssertEqual(hello.obj("params")?.obj("clientInfo")?.str("name"), "kwotabar")
    }

    func testFindsTheCodexInsideTheChatGPTAppFirst() {
        let chatgpt = "/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex"
        XCTAssertEqual(CodexLocator.find(home: "/Users/x", isExecutable: { $0 == chatgpt || $0 == "/opt/homebrew/bin/codex" }), chatgpt)
        XCTAssertEqual(CodexLocator.find(home: "/Users/x", isExecutable: { $0 == "/opt/homebrew/bin/codex" }), "/opt/homebrew/bin/codex")
        XCTAssertNil(CodexLocator.find(home: "/Users/x", isExecutable: { _ in false }))
    }

    func testFindsTheChatGPTAppWhereverMacOSSaysItIs() {
        let elsewhere = "/Users/x/Downloads/ChatGPT 2.app/Contents/Resources/codex-cli/bin/codex"
        let result = CodexLocator.search(home: "/Users/x", apps: ["/Users/x/Downloads/ChatGPT 2.app"],
                                         isExecutable: { $0 == elsewhere }, runsHere: { _ in true })
        XCTAssertEqual(result, .found(elsewhere))
        // Copies in the Trash don't count.
        XCTAssertEqual(CodexLocator.search(home: "/Users/x", apps: ["/Users/x/.Trash/ChatGPT.app"],
                                           isExecutable: { $0.contains("/.Trash/") }, runsHere: { _ in true }), .missing)
    }

    func testSkipsACodexMadeForTheOtherChip() {
        let chatgpt = "/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex"
        let brew = "/opt/homebrew/bin/codex"
        // The app's Codex can't run here, but Homebrew's can: use Homebrew's.
        XCTAssertEqual(CodexLocator.search(home: "/Users/x", isExecutable: { $0 == chatgpt || $0 == brew },
                                           runsHere: { $0 == brew }), .found(brew))
        // Only one that can't run here: say so instead of "not found".
        let only = CodexLocator.search(home: "/Users/x", isExecutable: { $0 == chatgpt }, runsHere: { _ in false })
        XCTAssertEqual(only, .cantRun(chatgpt))
        XCTAssertNil(only.program)
        XCTAssertEqual(only.path, chatgpt)
    }

    func testReadsWhichChipAProgramIsMadeFor() {
        // One chip: magic, then the chip type, little-endian.
        XCTAssertEqual(CodexChip.chips(header: [0xCF, 0xFA, 0xED, 0xFE, 0x0C, 0x00, 0x00, 0x01]), ["arm64"])
        XCTAssertEqual(CodexChip.chips(header: [0xCF, 0xFA, 0xED, 0xFE, 0x07, 0x00, 0x00, 0x01]), ["x86_64"])
        // Universal: magic, count, then 20 bytes per chip, big-endian.
        var fat: [UInt8] = [0xCA, 0xFE, 0xBA, 0xBE, 0, 0, 0, 2]
        fat += [0x01, 0, 0, 0x07] + [UInt8](repeating: 0, count: 16)
        fat += [0x01, 0, 0, 0x0C] + [UInt8](repeating: 0, count: 16)
        XCTAssertEqual(CodexChip.chips(header: fat), ["x86_64", "arm64"])
        // A script isn't a program file.
        XCTAssertNil(CodexChip.chips(header: Array("#!/bin/sh\n".utf8)))
    }

    func testLooksBehindTheChatGPTScriptForTheRealProgram() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("kwotabar-chip-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let bin = root.appendingPathComponent("codex-cli/bin")
        let macOS = root.appendingPathComponent("codex-cli/CodexCLI.app/Contents/MacOS")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
        let script = bin.appendingPathComponent("codex")
        try Data("#!/bin/sh\nexec ...\n".utf8).write(to: script)
        try Data([0xCF, 0xFA, 0xED, 0xFE, 0x0C, 0x00, 0x00, 0x01]).write(to: macOS.appendingPathComponent("codex"))
        XCTAssertEqual(CodexChip.programFile(for: script.path).map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path },
                       macOS.appendingPathComponent("codex").resolvingSymlinksInPath().path)
        XCTAssertTrue(CodexChip.runsHere(script.path, appleChip: true))
        XCTAssertFalse(CodexChip.runsHere(script.path, appleChip: false))
        // When it can't tell (no program behind the script), it says yes.
        try FileManager.default.removeItem(at: macOS.appendingPathComponent("codex"))
        XCTAssertTrue(CodexChip.runsHere(script.path, appleChip: false))
    }

    func testWatchesTheFoldersWhereCodexGetsInstalled() {
        let folders = CodexLocator.watchFolders(home: "/Users/x")
        for folder in ["/Applications", "/Users/x/Applications", "/opt/homebrew/bin", "/usr/local/bin",
                       "/Users/x/.local/bin", "/Users/x/.npm-global/bin", "/Users/x/.bun/bin",
                       "/Users/x/.volta/bin", "/Users/x/.nvm/versions/node"] {
            XCTAssertTrue(folders.contains(folder), folder)
        }
        XCTAssertEqual(folders.count, Set(folders).count)
    }

    func testWindowNamesWithoutDurations() {
        let result: JSONObject = ["rateLimits": ["primary": ["usedPercent": 10], "secondary": ["usedPercent": 20]]]
        let s = CodexParser.parse(result)
        XCTAssertEqual(s?.fiveHour?.used, 10)
        XCTAssertEqual(s?.weekly?.used, 20)
        XCTAssertNil(CodexParser.parse(["somethingElse": 1]))
        let monthly: JSONObject = ["rateLimits": ["primary": ["usedPercent": 5, "windowDurationMins": 43_200]]]
        XCTAssertEqual(CodexParser.parse(monthly)?.windows.first?.name, "30-day")
    }

    // MARK: Alerts

    func testCodexAlertsFireOncePerWindow() throws {
        var state = AlertState()
        let s = try snapshot("codex-ratelimits-busy")
        let now = Date(timeIntervalSince1970: 1_797_190_000)
        let first = AlertEngine.evaluateCodex(s, signedOut: false, now: now, state: &state, isEnabled: { _ in true })
        XCTAssertEqual(first.map(\.id), [.codexSession80])
        XCTAssertEqual(first.first?.title, "Codex 5-hour limit 80% used")
        XCTAssertTrue(AlertEngine.evaluateCodex(s, signedOut: false, now: now, state: &state, isEnabled: { _ in true }).isEmpty)

        var heavier = s
        heavier.main?.windows[1].usedPercent = 91
        let second = AlertEngine.evaluateCodex(heavier, signedOut: false, now: now, state: &state, isEnabled: { _ in true })
        XCTAssertEqual(second.map(\.id), [.codexWeekly90], "only the highest newly crossed threshold")
    }

    func testCodexSignedOutAlertOnceAndRearms() throws {
        var state = AlertState()
        let now = Date()
        XCTAssertEqual(AlertEngine.evaluateCodex(nil, signedOut: true, now: now, state: &state, isEnabled: { _ in true }).map(\.id), [.codexSignedOut])
        XCTAssertTrue(AlertEngine.evaluateCodex(nil, signedOut: true, now: now, state: &state, isEnabled: { _ in true }).isEmpty)
        _ = AlertEngine.evaluateCodex(try snapshot("codex-ratelimits-2026-12-13"), signedOut: false, now: now, state: &state, isEnabled: { _ in true })
        XCTAssertEqual(AlertEngine.evaluateCodex(nil, signedOut: true, now: now, state: &state, isEnabled: { _ in true }).map(\.id), [.codexSignedOut])
    }

    func testFreeResetReminderTheDayBefore() throws {
        var state = AlertState()
        let s = try snapshot("codex-ratelimits-2026-12-13")
        let expiry = try XCTUnwrap(s.nextFreeResetExpiry)
        XCTAssertTrue(AlertEngine.evaluateCodex(s, signedOut: false, now: expiry.addingTimeInterval(-3 * 86_400),
                                                state: &state, isEnabled: { _ in true }).isEmpty)
        let dayBefore = expiry.addingTimeInterval(-20 * 3_600)
        XCTAssertEqual(AlertEngine.evaluateCodex(s, signedOut: false, now: dayBefore, state: &state, isEnabled: { _ in true }).map(\.id),
                       [.codexResetExpiring])
        XCTAssertTrue(AlertEngine.evaluateCodex(s, signedOut: false, now: dayBefore.addingTimeInterval(600),
                                                state: &state, isEnabled: { _ in true }).isEmpty)
    }

    func testAlertStateSavedByTheEarlierVersionStillLoads() throws {
        let old = Data(#"{"metrics":{},"creditsOnNotified":false,"signedOutNotified":true,"formatNotified":false}"#.utf8)
        let s = try JSONDecoder().decode(AlertState.self, from: old)
        XCTAssertTrue(s.signedOutNotified)
        XCTAssertNil(s.codexSignedOutNotified)
    }

    // MARK: History

    func testCodexHistoryRoundTrip() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("codex-history-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = try HistoryStore(url: url)
        let s = try snapshot("codex-ratelimits-busy")
        let when = Date(timeIntervalSince1970: 1_797_190_000)
        try store.insertCodex(CodexHistoryRecord(codex: s, date: when))
        try store.insert(HistoryRecord(date: when, weekly: 5))
        let back = store.codexRecords(since: when.addingTimeInterval(-60))
        XCTAssertEqual(back.count, 1)
        XCTAssertEqual(back.first?.weekly, 46)
        XCTAssertEqual(back.first?.fiveHour, 82)
        XCTAssertEqual(back.first?.credits, 0)
        XCTAssertEqual(store.count(), 2)
        try store.prune(now: when.addingTimeInterval(91 * 86_400))
        XCTAssertEqual(store.count(), 0)
    }
}
