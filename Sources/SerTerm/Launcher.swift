import Darwin
import Foundation

enum SessionKind: String, Equatable, Hashable, Sendable {
    case terminal
    case claude
    case antigravity

    var displayName: String {
        switch self {
        case .terminal: return "Terminal"
        case .claude: return "Claude"
        case .antigravity: return "Antigravity"
        }
    }

    var binaryName: String? {
        switch self {
        case .terminal: return nil
        case .claude: return "claude"
        case .antigravity: return "agy"
        }
    }
}

enum LaunchMode: Equatable, Sendable {
    case continueSession
    case newSession

    var arguments: [String] {
        switch self {
        case .continueSession: return ["--continue"]
        case .newSession: return []
        }
    }
}

/// "Telefondan izle": Claude sessions start with `--remote-control` and show up in the Claude
/// mobile app and claude.ai/code. Needs a claude.ai plan login; API keys are not supported.
enum RemoteControlSetting {
    static let key = "serterm.claudeRemoteControl"
    static var isOn: Bool { UserDefaults.standard.bool(forKey: key) }
}

struct ShellLaunchSpec: Equatable, Sendable {
    let executable: String
    let arguments: [String]
    let workingDirectory: String
    let environment: [String]
}

enum Launcher {
    private static let pathCacheLock = NSLock()
    private static var cachedSearchPaths: [String]?

    /// Returns the user's configured login shell, falling back to `/bin/zsh`.
    static func loginShell() -> String {
        if let envShell = ProcessInfo.processInfo.environment["SHELL"],
           !envShell.isEmpty,
           FileManager.default.isExecutableFile(atPath: envShell) {
            return envShell
        }
        if let pw = getpwuid(getuid()), let rawShell = pw.pointee.pw_shell {
            let shell = String(cString: rawShell)
            if !shell.isEmpty, FileManager.default.isExecutableFile(atPath: shell) {
                return shell
            }
        }
        return "/bin/zsh"
    }

    /// POSIX single-quote escaping safe for paths/arguments containing spaces, quotes, `$`, backticks, etc.
    static func shellQuote(_ value: String) -> String {
        // Per Unicode scalar: Foundation's replace would treat `'` + U+0301 as one character and skip it.
        var quoted = String.UnicodeScalarView()
        quoted.append("'")
        for scalar in value.unicodeScalars {
            if scalar == "'" { quoted.append(contentsOf: "'\\''".unicodeScalars) } else { quoted.append(scalar) }
        }
        quoted.append("'")
        return String(quoted)
    }

    /// Encodes a project path the same way Claude Code names directories in `~/.claude/projects/`:
    /// every non-alphanumeric character is replaced with `-`.
    static func encodeClaudeProjectPath(_ path: String) -> String {
        let normalized = normalizePath(path)
        var result = String()
        result.reserveCapacity(normalized.count)
        for ch in normalized {
            if ch.isASCII && (ch.isLetter || ch.isNumber) {
                result.append(ch)
            } else {
                result.append("-")
            }
        }
        return result
    }

    /// Returns lowercased directory names currently present in `~/.claude/projects/`.
    static func existingClaudeSessionDirectoryNames(
        claudeProjectsDir: URL? = nil
    ) -> Set<String> {
        let fm = FileManager.default
        let baseDir = claudeProjectsDir
            ?? FileManager.userHome.appendingPathComponent(".claude/projects", isDirectory: true)

        guard let entries = try? fm.contentsOfDirectory(
            at: baseDir,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var names = Set<String>()
        names.reserveCapacity(entries.count)
        for entry in entries {
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: entry.path, isDirectory: &isDir), isDir.boolValue {
                names.insert(entry.lastPathComponent.lowercased())
            }
        }
        return names
    }

    /// Checks whether a prior Claude session exists using a pre-scanned set of directory names.
    static func hasPriorClaudeSession(
        for projectPath: String,
        existingSessionNames: Set<String>
    ) -> Bool {
        guard !existingSessionNames.isEmpty else { return false }
        let candidates = claudeEncodedCandidates(for: projectPath)
        return !candidates.isDisjoint(with: existingSessionNames)
    }

    /// Checks whether a prior Claude session directory exists for `projectPath` (case-insensitive).
    static func hasPriorClaudeSession(
        for projectPath: String,
        claudeProjectsDir: URL? = nil
    ) -> Bool {
        let existing = existingClaudeSessionDirectoryNames(claudeProjectsDir: claudeProjectsDir)
        return hasPriorClaudeSession(for: projectPath, existingSessionNames: existing)
    }

    /// `agy --continue` resumes the conversation recorded per folder in this cache file.
    static func hasPriorAntigravitySession(
        for projectPath: String,
        cacheFile: URL = FileManager.userHome.appendingPathComponent(".gemini/antigravity-cli/cache/last_conversations.json")
    ) -> Bool {
        guard let data = try? Data(contentsOf: cacheFile),
              let map = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        let target = URL(fileURLWithPath: projectPath).standardizedFileURL.path
        return map.keys.contains { URL(fileURLWithPath: $0).standardizedFileURL.path == target }
    }

    static let vsCodeAppURL = URL(fileURLWithPath: "/Applications/Visual Studio Code.app", isDirectory: true)

    /// Resolves VS Code via `code` CLI or `/Applications/Visual Studio Code.app`.
    static func resolveVSCode(
        searchPaths: [String]? = nil,
        homeDirectory: URL = FileManager.userHome
    ) -> (binaryPath: String?, appURL: URL?) {
        let binary = resolveBinary("code", searchPaths: searchPaths, homeDirectory: homeDirectory)
        let appURL: URL? = FileManager.default.fileExists(atPath: vsCodeAppURL.path) ? vsCodeAppURL : nil
        return (binary, appURL)
    }

    /// Resolves a CLI binary (`claude` or `agy`) via the login shell's PATH,
    /// falling back to `~/.local/bin/<name>`.
    static func resolveBinary(
        _ name: String,
        searchPaths: [String]? = nil,
        homeDirectory: URL = FileManager.userHome
    ) -> String? {
        let fm = FileManager.default
        let dirs = searchPaths ?? loginShellSearchPaths(homeDirectory: homeDirectory)

        for dir in dirs where !dir.isEmpty {
            let candidate = URL(fileURLWithPath: dir, isDirectory: true)
                .appendingPathComponent(name).path
            if fm.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }

        let fallback = homeDirectory
            .appendingPathComponent(".local/bin", isDirectory: true)
            .appendingPathComponent(name).path
        if fm.isExecutableFile(atPath: fallback) {
            return fallback
        }

        return nil
    }

    /// Clears the cached login shell PATH (e.g. on manual refresh).
    static func invalidatePathCache() {
        pathCacheLock.lock()
        cachedSearchPaths = nil
        pathCacheLock.unlock()
    }

    /// Builds the process launch specification for a plain interactive login shell tab.
    static func terminalLaunchSpec(
        directory: String,
        shell: String = loginShell()
    ) -> ShellLaunchSpec {
        ShellLaunchSpec(
            executable: shell,
            arguments: ["-l"],
            workingDirectory: directory,
            environment: shellEnvironment(shell: shell)
        )
    }

    /// Builds the process launch specification for a CLI tool (`claude`, `agy`):
    /// starts a login shell in the project directory, executes the command, and keeps
    /// an interactive login shell open after the command exits.
    static func commandLaunchSpec(
        binaryPath: String,
        arguments: [String],
        directory: String,
        shell: String = loginShell()
    ) -> ShellLaunchSpec {
        let quotedDir = shellQuote(directory)
        let quotedCommand = ([binaryPath] + arguments).map(shellQuote).joined(separator: " ")
        let quotedShell = shellQuote(shell)
        let script = "cd \(quotedDir) && \(quotedCommand); exec \(quotedShell) -l"

        return ShellLaunchSpec(
            executable: shell,
            arguments: ["-l", "-c", script],
            workingDirectory: directory,
            environment: shellEnvironment(shell: shell)
        )
    }

    static func shellEnvironment(shell: String = loginShell()) -> [String] {
        var env = ProcessInfo.processInfo.environment
        env["TERM"] = "xterm-256color"
        env["COLORTERM"] = "truecolor"
        env["SHELL"] = shell
        if env["LANG"] == nil {
            env["LANG"] = "en_US.UTF-8"
        }
        return env.map { "\($0.key)=\($0.value)" }.sorted()
    }

    /// Environment dictionary enriched with login shell search paths for background CLI subprocesses.
    static func processEnvironmentDictionary(
        homeDirectory: URL = FileManager.userHome
    ) -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        let searchPaths = loginShellSearchPaths(homeDirectory: homeDirectory)
        if !searchPaths.isEmpty {
            env["PATH"] = searchPaths.joined(separator: ":")
        }
        env["TERM"] = "xterm-256color"
        if env["LANG"] == nil {
            env["LANG"] = "en_US.UTF-8"
        }
        return env
    }

    // MARK: - Private Helpers

    private static func normalizePath(_ path: String) -> String {
        var normalized = path
        while normalized.count > 1 && normalized.hasSuffix("/") {
            normalized.removeLast()
        }
        return normalized
    }

    private static func claudeEncodedCandidates(for projectPath: String) -> Set<String> {
        var candidates: Set<String> = [
            encodeClaudeProjectPath(projectPath).lowercased()
        ]
        let url = URL(fileURLWithPath: projectPath)
        let standardized = url.standardizedFileURL.path
        candidates.insert(encodeClaudeProjectPath(standardized).lowercased())
        let resolved = url.resolvingSymlinksInPath().path
        candidates.insert(encodeClaudeProjectPath(resolved).lowercased())
        return candidates
    }

    private static func loginShellSearchPaths(homeDirectory: URL) -> [String] {
        pathCacheLock.lock()
        if let cached = cachedSearchPaths {
            pathCacheLock.unlock()
            return cached
        }
        pathCacheLock.unlock()

        var seen = Set<String>()
        var ordered: [String] = []

        func appendPaths(_ pathString: String) {
            for component in pathString.split(separator: ":").map(String.init) {
                let expanded = (component as NSString).expandingTildeInPath
                if !expanded.isEmpty && seen.insert(expanded).inserted {
                    ordered.append(expanded)
                }
            }
        }

        if let shellPath = queryLoginShellPATH() {
            appendPaths(shellPath)
        }
        if let processPath = ProcessInfo.processInfo.environment["PATH"] {
            appendPaths(processPath)
        }

        let extras = [
            homeDirectory.appendingPathComponent(".local/bin").path,
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "/usr/bin",
            "/bin"
        ]
        for extra in extras where seen.insert(extra).inserted {
            ordered.append(extra)
        }

        pathCacheLock.lock()
        cachedSearchPaths = ordered
        pathCacheLock.unlock()
        return ordered
    }

    private static func queryLoginShellPATH() -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: loginShell())
        process.arguments = ["-l", "-c", "printf '%s' \"$PATH\""]

        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr
        process.standardInput = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            return nil
        }

        let deadline = Date().addingTimeInterval(2.5)
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.02)
        }
        if process.isRunning {
            process.terminate()
            return nil
        }

        let data = stdout.fileHandleForReading.readDataToEndOfFile()
        guard let output = String(data: data, encoding: .utf8), !output.isEmpty else {
            return nil
        }
        return output.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

extension FileManager {
    /// Honors `$HOME` like other Unix tools (homeDirectoryForCurrentUser ignores it).
    static var userHome: URL {
        if let home = ProcessInfo.processInfo.environment["HOME"], !home.isEmpty {
            return URL(fileURLWithPath: home, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
    }
}
