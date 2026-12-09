import Foundation

/// Reads quota windows the same way CodexBar does, without needing CodexBar installed:
/// - Claude: OAuth token from the `Claude Code-credentials` keychain item -> `api.anthropic.com/api/oauth/usage`.
/// - Codex: `codex app-server` JSON-RPC `account/rateLimits/read`.
/// The token is only sent to api.anthropic.com and is never stored or logged.
enum DirectUsageService {
    static let claudeUsageURL = URL(string: "https://api.anthropic.com/api/oauth/usage")!

    static func fetchAll() -> [UsageProvider: CodexBarProviderEntry] {
        var result: [UsageProvider: CodexBarProviderEntry] = [:]
        let lock = NSLock()
        let jobs: [(UsageProvider, () -> [CodexBarRateWindow]?)] = [
            (.claude, fetchClaude),
            (.codex, fetchCodex),
        ]
        DispatchQueue.concurrentPerform(iterations: jobs.count) { i in
            guard let windows = jobs[i].1(), !windows.isEmpty else { return }
            let entry = CodexBarProviderEntry(
                provider: jobs[i].0, source: "direct", shortErrorMessage: nil,
                windows: windows, rateWindowLabels: nil
            )
            lock.lock(); result[jobs[i].0] = entry; lock.unlock()
        }
        return result
    }

    // MARK: Claude

    static func fetchClaude() -> [CodexBarRateWindow]? {
        guard let token = claudeAccessToken() else { return nil }
        var request = URLRequest(url: claudeUsageURL, timeoutInterval: 15)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let done = DispatchSemaphore(value: 0)
        var body: Data?
        URLSession.shared.dataTask(with: request) { data, response, _ in
            // shortcut: an expired token (401) just falls back; Claude Code refreshes it on next use.
            if (response as? HTTPURLResponse)?.statusCode == 200 { body = data }
            done.signal()
        }.resume()
        _ = done.wait(timeout: .now() + 20)
        return body.flatMap(parseClaudeUsage)
    }

    static func parseClaudeUsage(_ data: Data) -> [CodexBarRateWindow]? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let windows: [(String, CodexBarWindowSlot, Int)] = [
            ("five_hour", .primary, 300),
            ("seven_day", .secondary, 10080),
        ]
        return windows.compactMap { key, slot, minutes in
            guard let w = obj[key] as? [String: Any],
                  let used = (w["utilization"] as? NSNumber)?.doubleValue else { return nil }
            return CodexBarRateWindow(
                slot: slot, usedPercent: used, windowMinutes: minutes,
                resetDate: (w["resets_at"] as? String).flatMap(UsageFormatter.parseISO8601),
                rateWindowLabel: nil
            )
        }
    }

    /// Keychain first (how Claude Code stores it on macOS), then `~/.claude/.credentials.json`.
    static func claudeAccessToken() -> String? {
        let keychain = runCapture("/usr/bin/security",
                                  ["find-generic-password", "-s", "Claude Code-credentials", "-w"],
                                  timeout: 10)
        let file = try? Data(contentsOf: FileManager.userHome.appendingPathComponent(".claude/.credentials.json"))
        for raw in [keychain, file] {
            guard let raw,
                  let obj = try? JSONSerialization.jsonObject(with: raw) as? [String: Any],
                  let oauth = obj["claudeAiOauth"] as? [String: Any],
                  let token = oauth["accessToken"] as? String, !token.isEmpty else { continue }
            return token
        }
        return nil
    }

    // MARK: Codex

    static func fetchCodex() -> [CodexBarRateWindow]? {
        guard let codex = Launcher.resolveBinary("codex") else { return nil }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: codex)
        process.arguments = ["app-server"]
        let input = Pipe(), output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        defer {
            try? input.fileHandleForWriting.close()
            if process.isRunning { process.terminate() }
        }

        func send(_ json: String) {
            input.fileHandleForWriting.write(Data((json + "\n").utf8))
        }

        let reader = LineReader(handle: output.fileHandleForReading)
        let deadline = Date().addingTimeInterval(15)
        send(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"clientInfo":{"name":"umayworks","version":"1.0"}}}"#)
        guard reader.response(id: 1, until: deadline) != nil else { return nil }
        send(#"{"jsonrpc":"2.0","method":"initialized"}"#)
        send(#"{"jsonrpc":"2.0","id":2,"method":"account/rateLimits/read"}"#)
        guard let reply = reader.response(id: 2, until: deadline) else { return nil }
        return parseCodexRateLimits(reply)
    }

    static func parseCodexRateLimits(_ reply: [String: Any]) -> [CodexBarRateWindow]? {
        guard let result = reply["result"] as? [String: Any],
              let limits = result["rateLimits"] as? [String: Any] else { return nil }
        let slots: [(String, CodexBarWindowSlot)] = [("primary", .primary), ("secondary", .secondary)]
        return slots.compactMap { key, slot in
            guard let w = limits[key] as? [String: Any],
                  let used = (w["usedPercent"] as? NSNumber)?.doubleValue else { return nil }
            let resets = (w["resetsAt"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }
            return CodexBarRateWindow(
                slot: slot, usedPercent: used,
                windowMinutes: (w["windowDurationMins"] as? NSNumber)?.intValue,
                resetDate: resets, rateWindowLabel: nil
            )
        }
    }

    // MARK: Helpers

    private static func runCapture(_ path: String, _ args: [String], timeout: TimeInterval) -> Data? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = args
        let out = Pipe()
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let done = DispatchSemaphore(value: 0)
        var data = Data()
        DispatchQueue.global().async {
            data = out.fileHandleForReading.readDataToEndOfFile()
            done.signal()
        }
        if done.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            return nil
        }
        process.waitUntilExit()
        return process.terminationStatus == 0 ? data : nil
    }
}

/// Newline-delimited JSON reader with a deadline (JSON-RPC over stdio).
private final class LineReader {
    private let handle: FileHandle
    private var buffer = Data()

    init(handle: FileHandle) { self.handle = handle }

    func response(id: Int, until deadline: Date) -> [String: Any]? {
        while Date() < deadline {
            while let nl = buffer.firstIndex(of: 0x0A) {
                let line = buffer[buffer.startIndex..<nl]
                buffer.removeSubrange(buffer.startIndex...nl)
                if let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                   (obj["id"] as? NSNumber)?.intValue == id {
                    return obj
                }
            }
            let done = DispatchSemaphore(value: 0)
            var chunk = Data()
            DispatchQueue.global().async {
                chunk = self.handle.availableData
                done.signal()
            }
            let remaining = deadline.timeIntervalSinceNow
            guard remaining > 0, done.wait(timeout: .now() + remaining) == .success, !chunk.isEmpty else {
                return nil
            }
            buffer.append(chunk)
        }
        return nil
    }
}
