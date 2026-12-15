import Foundation

// MARK: - Provider Usage Models

enum ProviderUsageState<T: Equatable & Sendable>: Equatable, Sendable {
    case loading
    case available(T)
    case unavailable(reason: String)
    case notInstalled
}

enum UsageDataSource: String, Equatable, Sendable {
    case codexBar = "CodexBar"
    case local = "yerel"

    var tagLabel: String { rawValue }
}

enum UsageProvider: String, CaseIterable, Equatable, Hashable, Sendable {
    case claude
    case codex
    case antigravity
    case gemini

    var displayName: String {
        switch self {
        case .claude: return "Claude"
        case .codex: return "Codex"
        case .antigravity: return "Antigravity"
        case .gemini: return "Gemini"
        }
    }

    var cliTool: CLITool {
        switch self {
        case .claude: return .claude
        case .codex: return .codex
        case .antigravity: return .antigravity
        case .gemini: return .gemini
        }
    }
}

enum UsageBarLevel: Equatable, Sendable {
    case normal
    case warning   // < 30% remaining (amber)
    case critical  // < 10% remaining (red)

    static func level(forRemainingPercent remaining: Double) -> UsageBarLevel {
        let clamped = max(0, min(100, remaining))
        if clamped < 10.0 {
            return .critical
        }
        if clamped < 30.0 {
            return .warning
        }
        return .normal
    }
}

enum CodexBarWindowSlot: String, Equatable, Sendable {
    case primary
    case secondary
    case tertiary

    var fallbackLabel: String {
        switch self {
        case .primary: return "Birincil"
        case .secondary: return "İkincil"
        case .tertiary: return "Üçüncül"
        }
    }
}

struct CodexBarRateWindowLabels: Equatable, Sendable {
    let primary: String?
    let secondary: String?
}

struct CodexBarRateWindow: Identifiable, Equatable, Sendable {
    var id: String { "\(slot.rawValue)-\(windowMinutes ?? -1)" }
    let slot: CodexBarWindowSlot
    let usedPercent: Double
    let windowMinutes: Int?
    let resetDate: Date?
    let rateWindowLabel: String?

    var remainingPercent: Double {
        max(0, min(100, 100.0 - usedPercent))
    }

    /// Labels window by `windowMinutes` (300 -> "5 saat", 10080 -> "Haftalık"),
    /// rather than relying on primary/secondary order.
    var displayLabel: String {
        CodexBarUsageService.windowLabel(
            windowMinutes: windowMinutes,
            rateWindowLabel: rateWindowLabel,
            slot: slot
        )
    }
}

struct CodexBarProviderEntry: Equatable, Sendable {
    let provider: UsageProvider
    let source: String?
    let shortErrorMessage: String?
    let windows: [CodexBarRateWindow]
    let rateWindowLabels: CodexBarRateWindowLabels?

    var hasUsage: Bool {
        !windows.isEmpty
    }

    /// Windows sorted shorter-duration first (e.g. "5 saat" before "Haftalık").
    var orderedWindows: [CodexBarRateWindow] {
        windows.sorted { lhs, rhs in
            let lMin = lhs.windowMinutes ?? Int.max
            let rMin = rhs.windowMinutes ?? Int.max
            if lMin != rMin {
                return lMin < rMin
            }
            return slotOrder(lhs.slot) < slotOrder(rhs.slot)
        }
    }

    private func slotOrder(_ slot: CodexBarWindowSlot) -> Int {
        switch slot {
        case .primary: return 0
        case .secondary: return 1
        case .tertiary: return 2
        }
    }
}

struct NoLocalUsagePayload: Equatable, Sendable {}

enum ProviderCardState<LocalPayload: Equatable & Sendable>: Equatable, Sendable {
    case loading
    case codexBar([CodexBarRateWindow])
    case codexBarError(message: String)
    case local(LocalPayload)
    case unavailable(reason: String, source: UsageDataSource)
    case notInstalled(source: UsageDataSource)

    var sourceTag: String? {
        switch self {
        case .loading:
            return nil
        case .codexBar, .codexBarError:
            return UsageDataSource.codexBar.tagLabel
        case .local:
            return UsageDataSource.local.tagLabel
        case .unavailable(_, let source), .notInstalled(let source):
            return source.tagLabel
        }
    }

    var isMuted: Bool {
        switch self {
        case .codexBarError:
            return true
        default:
            return false
        }
    }
}

struct AntigravityLimitMetric: Equatable, Sendable {
    let label: String
    let percentRemaining: Int
    let resetDate: Date?
    let isEpoch1970: Bool
}

struct AntigravityGroupUsage: Identifiable, Equatable, Sendable {
    var id: String { name }
    let name: String
    let fiveHour: AntigravityLimitMetric?
    let weekly: AntigravityLimitMetric?
}

struct ClaudeTokenTotals: Equatable, Sendable {
    var inputTokens: Int64 = 0
    var outputTokens: Int64 = 0
    var cacheCreationInputTokens: Int64 = 0
    var cacheReadInputTokens: Int64 = 0

    var totalTokens: Int64 {
        inputTokens + outputTokens + cacheCreationInputTokens + cacheReadInputTokens
    }
}

struct ClaudeUsageData: Equatable, Sendable {
    let last5Hours: ClaudeTokenTotals
    let last7Days: ClaudeTokenTotals
    let scannedFileCount: Int
}

struct CodexRateLimit: Equatable, Sendable {
    let usedPercent: Double
    let windowMinutes: Int?
    let resetDate: Date?

    var remainingPercent: Double {
        max(0, min(100, 100.0 - usedPercent))
    }
}

struct CodexTokenCountEvent: Equatable, Sendable {
    let timestamp: Date?
    let totalTokens: Int64?
    let primaryRateLimit: CodexRateLimit?
    let secondaryRateLimit: CodexRateLimit?
}

struct CodexUsageData: Equatable, Sendable {
    let totalTokens: Int64?
    let primaryRateLimit: CodexRateLimit?
    let secondaryRateLimit: CodexRateLimit?
    let eventTimestamp: Date?
}

struct UsageSnapshot: Equatable, Sendable {
    var claude: ProviderCardState<ClaudeUsageData> = .loading
    var codex: ProviderCardState<CodexUsageData> = .loading
    var antigravity: ProviderCardState<[AntigravityGroupUsage]> = .loading
    var gemini: ProviderCardState<NoLocalUsagePayload> = .loading
    var lastUpdated: Date? = nil
}

// MARK: - Formatting & Date Parsing

enum UsageFormatter {
    private static let isoLock = NSLock()
    private static let isoWithFraction: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let isoStandard: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    static func parseISO8601(_ string: String) -> Date? {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        isoLock.lock()
        defer { isoLock.unlock() }
        if let date = isoWithFraction.date(from: trimmed) {
            return date
        }
        return isoStandard.date(from: trimmed)
    }

    static func isEpoch1970(_ date: Date?, rawString: String? = nil) -> Bool {
        if let raw = rawString?.trimmingCharacters(in: .whitespacesAndNewlines),
           raw == "1970-01-01T00:00:00Z" || raw == "1970-01-01T00:00:00.000Z" {
            return true
        }
        if let date {
            return abs(date.timeIntervalSince1970) < 1.0
        }
        return false
    }

    /// Formats a future reset date in Turkish, e.g. `"3 sa 12 dk sonra sıfırlanır"`.
    static func relativeResetString(for resetDate: Date, relativeTo now: Date = Date()) -> String? {
        if isEpoch1970(resetDate) {
            return nil
        }
        let diff = resetDate.timeIntervalSince(now)
        if diff <= 0 {
            return "sıfırlanmak üzere"
        }
        if diff < 60 {
            return "< 1 dk sonra sıfırlanır"
        }

        let totalMinutes = Int(diff / 60)
        let days = totalMinutes / (24 * 60)
        let hours = (totalMinutes % (24 * 60)) / 60
        let minutes = totalMinutes % 60

        if days > 0 {
            if hours > 0 {
                return "\(days) gün \(hours) sa sonra sıfırlanır"
            }
            return "\(days) gün sonra sıfırlanır"
        }
        if hours > 0 {
            if minutes > 0 {
                return "\(hours) sa \(minutes) dk sonra sıfırlanır"
            }
            return "\(hours) sa sonra sıfırlanır"
        }
        return "\(minutes) dk sonra sıfırlanır"
    }

    /// Formats token counts compactly, e.g. `850`, `48.3K`, `1.2M`, `2.5B`.
    static func compactTokenCount(_ count: Int64) -> String {
        let absCount = abs(count)
        let sign = count < 0 ? "-" : ""

        if absCount < 1_000 {
            return "\(count)"
        }

        let units: [(threshold: Double, suffix: String)] = [
            (1_000_000_000, "B"),
            (1_000_000, "M"),
            (1_000, "K")
        ]

        let value = Double(absCount)
        for (index, unit) in units.enumerated() where value >= unit.threshold {
            let scaled = value / unit.threshold
            if scaled >= 999.95, index > 0 {
                let nextUnit = units[index - 1]
                let nextScaled = value / nextUnit.threshold
                return "\(sign)\(formatDecimal(nextScaled))\(nextUnit.suffix)"
            }
            return "\(sign)\(formatDecimal(scaled))\(unit.suffix)"
        }
        return "\(count)"
    }

    private static func formatDecimal(_ value: Double) -> String {
        if value >= 100 {
            return String(format: "%.0f", locale: Locale(identifier: "en_US_POSIX"), value)
        }
        let formatted = String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), value)
        if formatted.hasSuffix(".0") {
            return String(formatted.dropLast(2))
        }
        return formatted
    }
}

// MARK: - Antigravity Parser & Runner

enum AntigravityUsageService {
    struct ParseResult: Equatable, Sendable {
        let groups: [AntigravityGroupUsage]
        let parsedRowCount: Int
    }

    /// Parses tab-separated `agy usage` output:
    /// `<group>\t<label>\t<NN%>\t<ISO8601 reset>`
    /// Hides groups whose reset is `1970-01-01T00:00:00Z` and which are 100% (unused).
    static func parseOutput(_ output: String) -> ParseResult {
        var groupOrder: [String] = []
        var groupMetrics: [String: (fiveHour: AntigravityLimitMetric?, weekly: AntigravityLimitMetric?, all: [AntigravityLimitMetric])] = [:]
        var parsedRowCount = 0

        for rawLine in output.split(whereSeparator: \.isNewline) {
            let line = String(rawLine)
            let cols = line.split(separator: "\t", omittingEmptySubsequences: false).map {
                String($0).trimmingCharacters(in: .whitespaces)
            }
            guard cols.count >= 4 else { continue }

            let groupName = cols[0]
            let label = cols[1]
            let percentRaw = cols[2]
            let resetRaw = cols[3]

            guard !groupName.isEmpty, !label.isEmpty else { continue }
            guard let percent = parsePercent(percentRaw) else { continue }

            let resetDate = UsageFormatter.parseISO8601(resetRaw)
            let isEpoch = UsageFormatter.isEpoch1970(resetDate, rawString: resetRaw)

            let metric = AntigravityLimitMetric(
                label: label,
                percentRemaining: percent,
                resetDate: isEpoch ? nil : resetDate,
                isEpoch1970: isEpoch
            )

            parsedRowCount += 1

            if groupMetrics[groupName] == nil {
                groupOrder.append(groupName)
                groupMetrics[groupName] = (nil, nil, [])
            }

            var bucket = groupMetrics[groupName]!
            bucket.all.append(metric)

            let lowerLabel = label.lowercased()
            if lowerLabel.contains("weekly") {
                bucket.weekly = metric
            } else if lowerLabel.contains("five hour") || lowerLabel.contains("5 hour") || lowerLabel.contains("5h") {
                bucket.fiveHour = metric
            }
            groupMetrics[groupName] = bucket
        }

        var visibleGroups: [AntigravityGroupUsage] = []
        for name in groupOrder {
            guard let bucket = groupMetrics[name] else { continue }
            let relevant = [bucket.fiveHour, bucket.weekly].compactMap { $0 }
            let checkSet = relevant.isEmpty ? bucket.all : relevant
            guard !checkSet.isEmpty else { continue }

            // Hide groups whose reset is 1970-01-01T00:00:00Z and which are 100% (unused).
            let isUnusedGroup = checkSet.allSatisfy { $0.isEpoch1970 && $0.percentRemaining == 100 }
            if isUnusedGroup {
                continue
            }

            guard bucket.fiveHour != nil || bucket.weekly != nil else { continue }

            visibleGroups.append(
                AntigravityGroupUsage(
                    name: name,
                    fiveHour: bucket.fiveHour,
                    weekly: bucket.weekly
                )
            )
        }

        return ParseResult(groups: visibleGroups, parsedRowCount: parsedRowCount)
    }

    static func fetch(binaryPath: String? = nil) -> ProviderUsageState<[AntigravityGroupUsage]> {
        guard let resolved = binaryPath ?? Launcher.resolveBinary("agy") else {
            return .unavailable(reason: "`agy` bulunamadı")
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: resolved)
        process.arguments = ["usage"]
        process.environment = Launcher.processEnvironmentDictionary()
        process.standardInput = FileHandle.nullDevice

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        do {
            try process.run()
        } catch {
            return .unavailable(reason: "agy çalıştırılamadı")
        }

        // Drain stdout & stderr concurrently so large outputs never block pipe buffers.
        let group = DispatchGroup()
        var stdoutData = Data()
        var stderrData = Data()

        group.enter()
        DispatchQueue.global(qos: .utility).async {
            stdoutData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }

        group.enter()
        DispatchQueue.global(qos: .utility).async {
            stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }

        let deadline = Date().addingTimeInterval(10.0)
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.03)
        }

        if process.isRunning {
            process.terminate()
            _ = group.wait(timeout: .now() + 0.5)
            return .unavailable(reason: "agy usage zaman aşımına uğradı")
        }

        _ = group.wait(timeout: .now() + 1.0)

        let stdoutText = String(data: stdoutData, encoding: .utf8) ?? ""
        let stderrText = String(data: stderrData, encoding: .utf8) ?? ""

        guard process.terminationStatus == 0 else {
            let firstErr = stderrText
                .split(whereSeparator: \.isNewline)
                .map { String($0).trimmingCharacters(in: .whitespaces) }
                .first(where: { !$0.isEmpty })
            let reason = firstErr.map { String($0.prefix(64)) } ?? "agy usage hata kodu \(process.terminationStatus)"
            return .unavailable(reason: reason)
        }

        let parsed = parseOutput(stdoutText)
        if parsed.parsedRowCount == 0 {
            return .unavailable(reason: "agy usage çıktısı boş")
        }
        return .available(parsed.groups)
    }

    private static func parsePercent(_ raw: String) -> Int? {
        let stripped = raw.replacingOccurrences(of: "%", with: "").trimmingCharacters(in: .whitespaces)
        guard !stripped.isEmpty, let value = Double(stripped) else { return nil }
        return max(0, min(100, Int(value.rounded())))
    }
}

// MARK: - Claude JSONL Scanner with mtime Cache

final class ClaudeUsageScanner: @unchecked Sendable {
    private struct Entry: Sendable {
        let timestamp: TimeInterval
        let inputTokens: Int64
        let outputTokens: Int64
        let cacheCreationInputTokens: Int64
        let cacheReadInputTokens: Int64
    }

    private struct CachedFile: Sendable {
        let mtime: TimeInterval
        let fileSize: UInt64
        let entries: [Entry]
    }

    private let lock = NSLock()
    private var fileCache: [String: CachedFile] = [:]

    static func defaultProjectsDirectory() -> URL {
        FileManager.userHome
            .appendingPathComponent(".claude/projects", isDirectory: true)
    }

    func scan(
        projectsDir: URL = defaultProjectsDirectory(),
        now: Date = Date()
    ) -> ProviderUsageState<ClaudeUsageData> {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: projectsDir.path, isDirectory: &isDir), isDir.boolValue else {
            return .unavailable(reason: "~/.claude/projects bulunamadı")
        }

        guard let projectDirs = try? fm.contentsOfDirectory(
            at: projectsDir,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return .unavailable(reason: "~/.claude/projects okunamadı")
        }

        let nowSec = now.timeIntervalSince1970
        let cutoff5h = nowSec - (5 * 3600)
        let cutoff7d = nowSec - (7 * 24 * 3600)
        let cacheRetentionCutoff = cutoff7d - 86_400

        var jsonlFiles: [URL] = []
        for dir in projectDirs {
            var subIsDir: ObjCBool = false
            guard fm.fileExists(atPath: dir.path, isDirectory: &subIsDir), subIsDir.boolValue else {
                continue
            }
            guard let files = try? fm.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey],
                options: [.skipsHiddenFiles]
            ) else {
                continue
            }
            for file in files where file.pathExtension.lowercased() == "jsonl" {
                jsonlFiles.append(file)
            }
        }

        guard !jsonlFiles.isEmpty else {
            return .unavailable(reason: "Oturum kaydı bulunamadı")
        }

        var totals5h = ClaudeTokenTotals()
        var totals7d = ClaudeTokenTotals()
        var activePaths = Set<String>()

        for fileURL in jsonlFiles {
            let path = fileURL.path
            activePaths.insert(path)

            let values = try? fileURL.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            let mtime = values?.contentModificationDate?.timeIntervalSince1970 ?? 0
            let fileSize = UInt64(max(0, values?.fileSize ?? 0))

            let entries: [Entry]
            if let cached = cachedEntry(for: path, mtime: mtime, fileSize: fileSize) {
                entries = cached.entries
            } else if mtime > 0 && mtime < cacheRetentionCutoff {
                // File has not been modified within the 7-day window (+1d margin).
                entries = []
                storeCache(path: path, cached: CachedFile(mtime: mtime, fileSize: fileSize, entries: []))
            } else {
                let parsed = Self.parseFile(at: fileURL, minTimestamp: cacheRetentionCutoff)
                entries = parsed
                storeCache(path: path, cached: CachedFile(mtime: mtime, fileSize: fileSize, entries: parsed))
            }

            for entry in entries {
                guard entry.timestamp >= cutoff7d, entry.timestamp <= nowSec + 300 else { continue }
                totals7d.inputTokens += entry.inputTokens
                totals7d.outputTokens += entry.outputTokens
                totals7d.cacheCreationInputTokens += entry.cacheCreationInputTokens
                totals7d.cacheReadInputTokens += entry.cacheReadInputTokens

                if entry.timestamp >= cutoff5h {
                    totals5h.inputTokens += entry.inputTokens
                    totals5h.outputTokens += entry.outputTokens
                    totals5h.cacheCreationInputTokens += entry.cacheCreationInputTokens
                    totals5h.cacheReadInputTokens += entry.cacheReadInputTokens
                }
            }
        }

        pruneCache(keeping: activePaths)

        return .available(
            ClaudeUsageData(
                last5Hours: totals5h,
                last7Days: totals7d,
                scannedFileCount: jsonlFiles.count
            )
        )
    }

    func cachedFileCount() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return fileCache.count
    }

    private func cachedEntry(for path: String, mtime: TimeInterval, fileSize: UInt64) -> CachedFile? {
        lock.lock()
        defer { lock.unlock() }
        guard let existing = fileCache[path],
              existing.mtime == mtime,
              existing.fileSize == fileSize else {
            return nil
        }
        return existing
    }

    private func storeCache(path: String, cached: CachedFile) {
        lock.lock()
        fileCache[path] = cached
        lock.unlock()
    }

    private func pruneCache(keeping activePaths: Set<String>) {
        lock.lock()
        for key in fileCache.keys where !activePaths.contains(key) {
            fileCache.removeValue(forKey: key)
        }
        lock.unlock()
    }

    private static let usageNeedle = Data("\"usage\"".utf8)

    private static func parseFile(at url: URL, minTimestamp: TimeInterval) -> [Entry] {
        guard let data = try? Data(contentsOf: url, options: [.mappedIfSafe]) else {
            return []
        }

        var entries: [Entry] = []
        data.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.bindMemory(to: UInt8.self).baseAddress else { return }
            let count = rawBuffer.count
            var lineStart = 0

            while lineStart < count {
                var lineEnd = lineStart
                while lineEnd < count && base[lineEnd] != 0x0A {
                    lineEnd += 1
                }
                var trimmedEnd = lineEnd
                if trimmedEnd > lineStart && base[trimmedEnd - 1] == 0x0D {
                    trimmedEnd -= 1
                }

                let length = trimmedEnd - lineStart
                if length > 20 {
                    let lineData = Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: base + lineStart),
                                        count: length,
                                        deallocator: .none)
                    if lineData.range(of: usageNeedle) != nil,
                       let entry = parseLine(lineData),
                       entry.timestamp >= minTimestamp {
                        entries.append(entry)
                    }
                }

                lineStart = lineEnd + 1
            }
        }
        return entries
    }

    private static func parseLine(_ lineData: Data) -> Entry? {
        guard let json = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] else {
            return nil
        }

        guard let message = json["message"] as? [String: Any],
              let usage = message["usage"] as? [String: Any] else {
            return nil
        }

        let timestamp: TimeInterval?
        if let tsString = json["timestamp"] as? String {
            timestamp = UsageFormatter.parseISO8601(tsString)?.timeIntervalSince1970
        } else if let tsNum = json["timestamp"] as? NSNumber {
            let raw = tsNum.doubleValue
            timestamp = raw > 1e12 ? raw / 1000.0 : raw
        } else {
            timestamp = nil
        }

        guard let ts = timestamp else { return nil }

        let input = int64Value(usage["input_tokens"])
        let output = int64Value(usage["output_tokens"])
        let cacheCreate = int64Value(usage["cache_creation_input_tokens"])
        let cacheRead = int64Value(usage["cache_read_input_tokens"])

        guard input != nil || output != nil || cacheCreate != nil || cacheRead != nil else {
            return nil
        }

        return Entry(
            timestamp: ts,
            inputTokens: max(0, input ?? 0),
            outputTokens: max(0, output ?? 0),
            cacheCreationInputTokens: max(0, cacheCreate ?? 0),
            cacheReadInputTokens: max(0, cacheRead ?? 0)
        )
    }

    private static func int64Value(_ raw: Any?) -> Int64? {
        if let num = raw as? NSNumber {
            return num.int64Value
        }
        return nil
    }
}

// MARK: - Codex Session Scanner & Parser

enum CodexUsageService {
    private static let tokenCountNeedle = Data("\"token_count\"".utf8)

    static func defaultCodexDirectory() -> URL {
        FileManager.userHome
            .appendingPathComponent(".codex", isDirectory: true)
    }

    /// Scans `~/.codex/sessions/**/*.jsonl` only (never reads `auth.json` or credentials).
    static func scan(codexDir: URL = defaultCodexDirectory()) -> ProviderUsageState<CodexUsageData> {
        let fm = FileManager.default
        var isCodexDir: ObjCBool = false
        guard fm.fileExists(atPath: codexDir.path, isDirectory: &isCodexDir), isCodexDir.boolValue else {
            return .notInstalled
        }

        let sessionsDir = codexDir.appendingPathComponent("sessions", isDirectory: true)
        var isSessionsDir: ObjCBool = false
        guard fm.fileExists(atPath: sessionsDir.path, isDirectory: &isSessionsDir), isSessionsDir.boolValue else {
            return .unavailable(reason: "Oturum dizini yok")
        }

        guard let enumerator = fm.enumerator(
            at: sessionsDir,
            includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return .unavailable(reason: "Oturum dizini okunamadı")
        }

        var jsonlFiles: [(url: URL, mtime: Date)] = []
        for case let fileURL as URL in enumerator {
            guard fileURL.pathExtension.lowercased() == "jsonl" else { continue }
            let values = try? fileURL.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey])
            guard values?.isRegularFile != false else { continue }
            jsonlFiles.append((fileURL, values?.contentModificationDate ?? .distantPast))
        }

        guard !jsonlFiles.isEmpty else {
            return .unavailable(reason: "Oturum kaydı bulunamadı")
        }

        jsonlFiles.sort { $0.mtime > $1.mtime }

        for candidate in jsonlFiles {
            if let data = latestTokenCount(inFile: candidate.url) {
                return .available(data)
            }
        }

        return .unavailable(reason: "token_count olayı bulunamadı")
    }

    static func latestTokenCount(inFile url: URL) -> CodexUsageData? {
        guard let data = try? Data(contentsOf: url, options: [.mappedIfSafe]) else {
            return nil
        }
        return latestTokenCount(inData: data)
    }

    static func latestTokenCount(inData data: Data) -> CodexUsageData? {
        var latestEvent: CodexTokenCountEvent?
        var fallbackTotalTokens: Int64?

        // Split lines and inspect from the end so we locate the latest event quickly.
        let lines = splitLines(data)
        for lineData in lines.reversed() {
            guard lineData.range(of: tokenCountNeedle) != nil else { continue }
            guard let event = parseTokenCountLine(lineData) else { continue }

            if latestEvent == nil {
                if event.totalTokens != nil || event.primaryRateLimit != nil || event.secondaryRateLimit != nil {
                    latestEvent = event
                    if event.totalTokens != nil {
                        break
                    }
                }
            } else if fallbackTotalTokens == nil, let tokens = event.totalTokens {
                fallbackTotalTokens = tokens
                break
            }
        }

        guard let event = latestEvent else { return nil }
        return CodexUsageData(
            totalTokens: event.totalTokens ?? fallbackTotalTokens,
            primaryRateLimit: event.primaryRateLimit,
            secondaryRateLimit: event.secondaryRateLimit,
            eventTimestamp: event.timestamp
        )
    }

    static func parseTokenCountLine(_ lineData: Data) -> CodexTokenCountEvent? {
        guard let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] else {
            return nil
        }

        let eventDict: [String: Any]
        if let type = obj["type"] as? String, type == "token_count" {
            eventDict = obj
        } else if let payload = obj["payload"] as? [String: Any],
                  let payloadType = payload["type"] as? String,
                  payloadType == "token_count" {
            eventDict = payload
        } else {
            return nil
        }

        let timestamp = parseTimestamp(obj["timestamp"] ?? eventDict["timestamp"])

        let infoDict = eventDict["info"] as? [String: Any]
        let totalUsageDict = (infoDict?["total_token_usage"] as? [String: Any])
            ?? (eventDict["total_token_usage"] as? [String: Any])
        let totalTokens = (totalUsageDict?["total_tokens"] as? NSNumber)?.int64Value

        let rateLimitsDict = (eventDict["rate_limits"] as? [String: Any])
            ?? (infoDict?["rate_limits"] as? [String: Any])
        let primary = parseRateLimit(rateLimitsDict?["primary"], referenceTimestamp: timestamp)
        let secondary = parseRateLimit(rateLimitsDict?["secondary"], referenceTimestamp: timestamp)

        return CodexTokenCountEvent(
            timestamp: timestamp,
            totalTokens: totalTokens,
            primaryRateLimit: primary,
            secondaryRateLimit: secondary
        )
    }

    private static func parseRateLimit(_ raw: Any?, referenceTimestamp: Date?) -> CodexRateLimit? {
        // Safely returns nil for NSNull / missing / non-object values.
        guard let dict = raw as? [String: Any],
              let usedNumber = dict["used_percent"] as? NSNumber else {
            return nil
        }

        let usedPercent = usedNumber.doubleValue
        let windowMinutes = (dict["window_minutes"] as? NSNumber)?.intValue

        var resetDate: Date?
        if let resetVal = dict["resets_at"] {
            resetDate = parseTimestamp(resetVal)
        } else if let resetsIn = (dict["resets_in_seconds"] as? NSNumber)?.doubleValue {
            let base = referenceTimestamp ?? Date()
            resetDate = base.addingTimeInterval(resetsIn)
        }

        return CodexRateLimit(
            usedPercent: usedPercent,
            windowMinutes: windowMinutes,
            resetDate: resetDate
        )
    }

    private static func parseTimestamp(_ raw: Any?) -> Date? {
        if let str = raw as? String {
            return UsageFormatter.parseISO8601(str)
        }
        if let num = raw as? NSNumber {
            let value = num.doubleValue
            guard value > 0 else { return nil }
            let seconds = value > 1e12 ? value / 1000.0 : value
            return Date(timeIntervalSince1970: seconds)
        }
        return nil
    }

    private static func splitLines(_ data: Data) -> [Data] {
        var result: [Data] = []
        data.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.bindMemory(to: UInt8.self).baseAddress else { return }
            let count = rawBuffer.count
            var start = 0
            while start < count {
                var end = start
                while end < count && base[end] != 0x0A {
                    end += 1
                }
                var trimmed = end
                if trimmed > start && base[trimmed - 1] == 0x0D {
                    trimmed -= 1
                }
                if trimmed > start {
                    result.append(Data(bytes: base + start, count: trimmed - start))
                }
                start = end + 1
            }
        }
        return result
    }
}

// MARK: - CodexBar CLI Service (v3 Preferred Source)

enum CodexBarUsageService {
    static let defaultCLIPath = "/Applications/CodexBar.app/Contents/Helpers/CodexBarCLI"
    static let defaultTimeout: TimeInterval = 60.0

    struct FetchResult: Equatable, Sendable {
        let entriesByProvider: [UsageProvider: CodexBarProviderEntry]
        let exitCode: Int32
    }

    // Strictly whitelisted JSON fields only — privacy: never decode, log, or store
    // accountEmail, identity, or any other unlisted fields.
    private struct RawEntry: Decodable {
        let provider: String?
        let source: String?
        let error: RawError?
        let usage: RawUsage?
        let rateWindowLabels: RawRateWindowLabels?
    }

    private struct RawError: Decodable {
        let message: String?
    }

    private struct RawUsage: Decodable {
        let primary: RawWindow?
        let secondary: RawWindow?
        let tertiary: RawWindow?
    }

    private struct RawWindow: Decodable {
        let usedPercent: Double?
        let windowMinutes: Int?
        let resetsAt: String?
    }

    private struct RawRateWindowLabels: Decodable {
        let primary: String?
        let secondary: String?
    }

    static func isAvailable(cliPath: String = defaultCLIPath) -> Bool {
        FileManager.default.isExecutableFile(atPath: cliPath)
    }

    /// Runs `CodexBarCLI usage --provider all --json` in the background.
    /// Exit code 1 occurs when any provider fails — stdout is still parsed.
    /// Queries only the providers we show, in parallel: `--provider all` asks 100+ providers
    /// and one stalled provider would otherwise block the whole panel.
    static func fetchTracked(
        cliPath: String = defaultCLIPath,
        timeout: TimeInterval = defaultTimeout,
        providers: [UsageProvider] = UsageProvider.allCases
    ) -> FetchResult? {
        guard !providers.isEmpty else { return nil }
        var results = [FetchResult?](repeating: nil, count: providers.count)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: providers.count) { i in
            let r = fetch(cliPath: cliPath, timeout: timeout, provider: providers[i].rawValue)
            lock.lock(); results[i] = r; lock.unlock()
        }
        let fetched = results.compactMap { $0 }
        guard !fetched.isEmpty else { return nil }
        var merged: [UsageProvider: CodexBarProviderEntry] = [:]
        for r in fetched { merged.merge(r.entriesByProvider) { current, _ in current } }
        return FetchResult(entriesByProvider: merged, exitCode: fetched.map(\.exitCode).max() ?? 0)
    }

    static func fetch(
        cliPath: String = defaultCLIPath,
        timeout: TimeInterval = defaultTimeout,
        provider: String = "all"
    ) -> FetchResult? {
        guard isAvailable(cliPath: cliPath) else {
            return nil
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: cliPath)
        process.arguments = ["usage", "--provider", provider, "--json"]
        process.environment = Launcher.processEnvironmentDictionary()
        process.standardInput = FileHandle.nullDevice

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        do {
            try process.run()
        } catch {
            return nil
        }

        // Drain stdout & stderr concurrently so large outputs never block pipe buffers.
        let group = DispatchGroup()
        var stdoutData = Data()

        group.enter()
        DispatchQueue.global(qos: .utility).async {
            stdoutData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }

        group.enter()
        DispatchQueue.global(qos: .utility).async {
            _ = stderrPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }

        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning && Date() < deadline {
            if Task.isCancelled {
                process.terminate()
                _ = group.wait(timeout: .now() + 0.5)
                return nil
            }
            Thread.sleep(forTimeInterval: 0.05)
        }

        if process.isRunning {
            process.terminate()
            _ = group.wait(timeout: .now() + 0.5)
            return nil
        }

        _ = group.wait(timeout: .now() + 1.0)

        // Exit code is 1 when any provider fails — still parse stdout.
        return parseOutput(stdoutData, exitCode: process.terminationStatus)
    }

    /// Parses CodexBar JSON stdout regardless of non-zero exit code (e.g. exit code 1).
    static func parseOutput(_ data: Data, exitCode: Int32 = 0) -> FetchResult? {
        guard !data.isEmpty else { return nil }
        guard let rawEntries = try? JSONDecoder().decode([RawEntry].self, from: data) else {
            return nil
        }

        var byProvider: [UsageProvider: CodexBarProviderEntry] = [:]

        for raw in rawEntries {
            guard let rawProvider = raw.provider?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                  let provider = UsageProvider(rawValue: rawProvider) else {
                continue
            }

            let labels: CodexBarRateWindowLabels?
            if let rawLabels = raw.rateWindowLabels {
                labels = CodexBarRateWindowLabels(
                    primary: rawLabels.primary,
                    secondary: rawLabels.secondary
                )
            } else {
                labels = nil
            }

            var windows: [CodexBarRateWindow] = []
            if let rawUsage = raw.usage {
                if let w = makeWindow(rawUsage.primary, slot: .primary, rateLabel: labels?.primary) {
                    windows.append(w)
                }
                if let w = makeWindow(rawUsage.secondary, slot: .secondary, rateLabel: labels?.secondary) {
                    windows.append(w)
                }
                if let w = makeWindow(rawUsage.tertiary, slot: .tertiary, rateLabel: nil) {
                    windows.append(w)
                }
            }

            let shortError: String? = raw.error.map { shortErrorMessage(from: $0.message) }

            byProvider[provider] = CodexBarProviderEntry(
                provider: provider,
                source: raw.source,
                shortErrorMessage: shortError,
                windows: windows,
                rateWindowLabels: labels
            )
        }

        return FetchResult(entriesByProvider: byProvider, exitCode: exitCode)
    }

    /// Labels windows by `windowMinutes` (300 -> "5 saat", 10080 -> "Haftalık"),
    /// falling back to `rateWindowLabel` or slot name only when `windowMinutes` is absent.
    static func windowLabel(
        windowMinutes: Int?,
        rateWindowLabel: String? = nil,
        slot: CodexBarWindowSlot = .primary
    ) -> String {
        if let minutes = windowMinutes, minutes > 0 {
            switch minutes {
            case 300:
                return "5 saat"
            case 10_080:
                return "Haftalık"
            default:
                if minutes >= 1440 && minutes % 1440 == 0 {
                    return "\(minutes / 1440) gün"
                }
                if minutes >= 60 && minutes % 60 == 0 {
                    return "\(minutes / 60) saat"
                }
                return "\(minutes) dk"
            }
        }
        if let label = rateWindowLabel?.trimmingCharacters(in: .whitespacesAndNewlines), !label.isEmpty {
            return label
        }
        return slot.fallbackLabel
    }

    /// Maps raw provider error text to a short user-facing Turkish message.
    static func shortErrorMessage(from rawMessage: String?) -> String {
        let trimmed = rawMessage?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !trimmed.isEmpty else {
            return "Kullanım alınamadı"
        }

        let lower = trimmed.lowercased()
        if lower.contains("not logged in")
            || lower.contains("not authenticated")
            || lower.contains("unauthenticated")
            || lower.contains("login required")
            || lower.contains("sign in")
            || lower.contains("authenticate")
            || lower.contains("no credentials")
            || lower.contains("unauthorized")
            || lower.contains("401") {
            return "Giriş yapılmamış"
        }
        if lower.contains("not installed")
            || lower.contains("not found")
            || lower.contains("no such file")
            || lower.contains("missing cli") {
            return "Kurulu değil"
        }
        if lower.contains("timed out") || lower.contains("timeout") {
            return "Zaman aşımı"
        }
        if lower.contains("rate limit") || lower.contains("too many requests") || lower.contains("429") {
            return "Hız limiti aşıldı"
        }
        if lower.contains("offline") || lower.contains("network") || lower.contains("could not connect") {
            return "Bağlantı hatası"
        }

        let firstLine = trimmed
            .split(whereSeparator: \.isNewline)
            .map { String($0).trimmingCharacters(in: .whitespaces) }
            .first(where: { !$0.isEmpty }) ?? trimmed

        let firstSentence: String
        if let dotIdx = firstLine.firstIndex(of: "."), firstLine.distance(from: firstLine.startIndex, to: dotIdx) >= 8 {
            firstSentence = String(firstLine[..<dotIdx])
        } else {
            firstSentence = firstLine
        }

        if firstSentence.count > 48 {
            return String(firstSentence.prefix(47)) + "…"
        }
        return firstSentence
    }

    private static func makeWindow(
        _ raw: RawWindow?,
        slot: CodexBarWindowSlot,
        rateLabel: String?
    ) -> CodexBarRateWindow? {
        guard let raw, let used = raw.usedPercent else {
            return nil
        }
        let parsedDate = raw.resetsAt.flatMap { UsageFormatter.parseISO8601($0) }
        let isEpoch = UsageFormatter.isEpoch1970(parsedDate, rawString: raw.resetsAt)

        return CodexBarRateWindow(
            slot: slot,
            usedPercent: used,
            windowMinutes: raw.windowMinutes,
            resetDate: isEpoch ? nil : parsedDate,
            rateWindowLabel: rateLabel
        )
    }
}

// MARK: - Usage ViewModel (5 min via CodexBar / 60 s local + manual refresh)

@MainActor
final class UsageViewModel: ObservableObject {
    @Published var snapshot = UsageSnapshot()
    @Published var isRefreshing: Bool = false

    private let claudeScanner = ClaudeUsageScanner()
    private var periodicTask: Task<Void, Never>?
    private var refreshTask: Task<Void, Never>?

    init() {
        startPeriodicRefresh()
    }

    deinit {
        periodicTask?.cancel()
        refreshTask?.cancel()
    }

    nonisolated static func resolveProviderState<LocalPayload: Equatable & Sendable>(
        codexBarEntry: CodexBarProviderEntry?,
        localState: ProviderUsageState<LocalPayload>?,
        codexBarAvailable: Bool,
        codexBarSucceeded: Bool
    ) -> ProviderCardState<LocalPayload> {
        if let entry = codexBarEntry, entry.hasUsage {
            return .codexBar(entry.orderedWindows)
        }

        if let localState {
            switch localState {
            case .available(let payload):
                return .local(payload)
            case .notInstalled:
                if let errMsg = codexBarEntry?.shortErrorMessage {
                    return .codexBarError(message: errMsg)
                }
                return .notInstalled(source: .local)
            case .unavailable(let reason):
                if let errMsg = codexBarEntry?.shortErrorMessage {
                    return .codexBarError(message: errMsg)
                }
                return .unavailable(reason: reason, source: .local)
            case .loading:
                if let errMsg = codexBarEntry?.shortErrorMessage {
                    return .codexBarError(message: errMsg)
                }
                return .loading
            }
        }

        // No local source exists for this provider (e.g. Gemini).
        if let errMsg = codexBarEntry?.shortErrorMessage {
            return .codexBarError(message: errMsg)
        }
        if codexBarAvailable {
            let message = codexBarSucceeded ? "Veri yok" : "CodexBar yanıt vermedi"
            return .codexBarError(message: message)
        }
        return .unavailable(reason: "CodexBar kurulu değil", source: .local)
    }

    func refresh(invalidatePathCache: Bool = false) {
        if invalidatePathCache {
            Launcher.invalidatePathCache()
        }
        refreshTask?.cancel()
        isRefreshing = true

        let scanner = claudeScanner
        refreshTask = Task.detached(priority: .utility) { [weak self] in
            // Direct sources first (same endpoints CodexBar uses); CodexBar only fills the gaps.
            let direct = DirectUsageService.fetchAll()
            // Antigravity: `agy usage` is the direct source (CodexBar wraps the same CLI but drops the model-group names).
            let missing = UsageProvider.allCases.filter { direct[$0] == nil && $0 != .antigravity }
            let codexBarAvailable = CodexBarUsageService.isAvailable()
            let codexBarResult: CodexBarUsageService.FetchResult? = codexBarAvailable
                ? CodexBarUsageService.fetchTracked(providers: missing)
                : nil

            guard !Task.isCancelled else { return }

            let codexBarSucceeded = codexBarResult != nil || missing.isEmpty
            let entries = direct.merging(codexBarResult?.entriesByProvider ?? [:]) { current, _ in current }
            let claudeEntry = entries[.claude]
            let codexEntry = entries[.codex]
            let agyEntry = entries[.antigravity]
            let geminiEntry = entries[.gemini]

            let needLocalClaude = !(claudeEntry?.hasUsage ?? false)
            let needLocalCodex = !(codexEntry?.hasUsage ?? false)
            let needLocalAgy = !(agyEntry?.hasUsage ?? false)

            async let localClaudeTask: ProviderUsageState<ClaudeUsageData>? = needLocalClaude ? scanner.scan() : nil
            async let localCodexTask: ProviderUsageState<CodexUsageData>? = needLocalCodex ? CodexUsageService.scan() : nil
            async let localAgyTask: ProviderUsageState<[AntigravityGroupUsage]>? = needLocalAgy ? AntigravityUsageService.fetch() : nil

            let (localClaude, localCodex, localAgy) = await (localClaudeTask, localCodexTask, localAgyTask)
            guard !Task.isCancelled else { return }

            let updated = UsageSnapshot(
                claude: Self.resolveProviderState(
                    codexBarEntry: claudeEntry,
                    localState: localClaude,
                    codexBarAvailable: codexBarAvailable,
                    codexBarSucceeded: codexBarSucceeded
                ),
                codex: Self.resolveProviderState(
                    codexBarEntry: codexEntry,
                    localState: localCodex,
                    codexBarAvailable: codexBarAvailable,
                    codexBarSucceeded: codexBarSucceeded
                ),
                antigravity: Self.resolveProviderState(
                    codexBarEntry: agyEntry,
                    localState: localAgy,
                    codexBarAvailable: codexBarAvailable,
                    codexBarSucceeded: codexBarSucceeded
                ),
                gemini: Self.resolveProviderState(
                    codexBarEntry: geminiEntry,
                    localState: nil as ProviderUsageState<NoLocalUsagePayload>?,
                    codexBarAvailable: codexBarAvailable,
                    codexBarSucceeded: codexBarSucceeded
                ),
                lastUpdated: Date()
            )

            await MainActor.run { [weak self] in
                guard let self else { return }
                self.snapshot = updated
                self.isRefreshing = false
            }
        }
    }

    private func startPeriodicRefresh() {
        refresh()
        periodicTask?.cancel()
        periodicTask = Task { [weak self] in
            while !Task.isCancelled {
                let intervalSeconds = 180 // gentle on api.anthropic.com; manual refresh is instant
                try? await Task.sleep(for: .seconds(intervalSeconds))
                guard !Task.isCancelled else { break }
                self?.refresh()
            }
        }
    }
}
