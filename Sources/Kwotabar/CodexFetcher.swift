import Foundation
import KwotabarCore

/// Asks the Codex program for your Codex limits.
///
/// It starts Codex in read-only mode (`codex -s read-only -a never app-server`), sends two messages,
/// `initialize` and `account/rateLimits/read`, reads the answer, and closes Codex again. Codex uses its
/// own saved login; Kwotabar never reads Codex's files or tokens. Only the requests in
/// `CodexRPC.allowedMethods` can be sent.
enum CodexFetcher {
    static func fetch(executable: String, timeout: TimeInterval = 25) async -> CodexOutcome {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                continuation.resume(returning: run(executable: executable, timeout: timeout))
            }
        }
    }

    private static func run(executable: String, timeout: TimeInterval) -> CodexOutcome {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = ["-s", "read-only", "-a", "never", "app-server"]
        var env = ProcessInfo.processInfo.environment
        // Codex's own folder first: a separately installed Codex may need the tools next to it (such as node).
        let own = URL(fileURLWithPath: executable).deletingLastPathComponent().path
        env["PATH"] = own + ":/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        process.environment = env
        // A neutral folder, so Codex doesn't pick up any project's settings.
        process.currentDirectoryURL = FileManager.default.temporaryDirectory
        let input = Pipe()
        let output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice

        do { try process.run() } catch {
            return .failed("Couldn't start Codex")
        }
        let lines = LineCollector(output.fileHandleForReading)
        defer {
            try? input.fileHandleForWriting.close()
            stop(process)
            lines.close()
        }
        let deadline = Date().addingTimeInterval(timeout)
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"

        do {
            try input.fileHandleForWriting.write(contentsOf: try CodexRPC.initialize(id: 1, version: version))
            guard await_(1, lines, deadline) != nil else { return .failed("Codex didn't answer") }
            try input.fileHandleForWriting.write(contentsOf: try CodexRPC.message(id: nil, method: "initialized"))
            try input.fileHandleForWriting.write(contentsOf: try CodexRPC.message(id: 2, method: "account/rateLimits/read"))
        } catch {
            return .failed("Couldn't talk to Codex")
        }
        guard let reply = await_(2, lines, deadline) else { return .failed("Codex didn't answer in time") }
        return CodexRPC.outcome(reply)
    }

    /// Waits for the reply to request `id`, skipping Codex's other notices.
    private static func await_(_ id: Int, _ lines: LineCollector, _ deadline: Date) -> CodexRPC.Reply? {
        while let line = lines.next(before: deadline) {
            if let reply = CodexRPC.reply(to: id, line: line) { return reply }
        }
        return nil
    }

    /// Codex exits by itself once its input is closed; if it doesn't, it's stopped.
    private static func stop(_ process: Process) {
        let soft = Date().addingTimeInterval(3)
        while process.isRunning, Date() < soft { usleep(50_000) }
        guard process.isRunning else { return }
        process.terminate()
        let hard = Date().addingTimeInterval(2)
        while process.isRunning, Date() < hard { usleep(50_000) }
        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
    }
}

/// Collects output from Codex one line at a time, with a time limit for each wait.
private final class LineCollector {
    private let handle: FileHandle
    private let lock = NSLock()
    private let signal = DispatchSemaphore(value: 0)
    private var buffer = Data()
    private var lines: [Data] = []
    private var finished = false
    private static let maxBuffer = 8 * 1_024 * 1_024

    init(_ handle: FileHandle) {
        self.handle = handle
        handle.readabilityHandler = { [weak self] h in
            let chunk = h.availableData
            self?.append(chunk)
        }
    }

    private func append(_ chunk: Data) {
        lock.lock()
        if chunk.isEmpty {
            finished = true
        } else {
            buffer.append(chunk)
            while let nl = buffer.firstIndex(of: 0x0A) {
                let line = buffer[buffer.startIndex..<nl]
                if !line.isEmpty { lines.append(Data(line)) }
                buffer.removeSubrange(buffer.startIndex...nl)
            }
            if buffer.count > Self.maxBuffer { buffer.removeAll(); finished = true }
        }
        lock.unlock()
        signal.signal()
    }

    func next(before deadline: Date) -> Data? {
        while true {
            lock.lock()
            if !lines.isEmpty {
                let l = lines.removeFirst()
                lock.unlock()
                return l
            }
            let done = finished
            lock.unlock()
            if done { return nil }
            let remaining = deadline.timeIntervalSinceNow
            if remaining <= 0 { return nil }
            if signal.wait(timeout: .now() + remaining) == .timedOut { return nil }
        }
    }

    func close() {
        handle.readabilityHandler = nil
    }
}
