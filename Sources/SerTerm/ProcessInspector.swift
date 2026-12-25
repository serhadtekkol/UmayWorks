import Darwin
import Foundation

enum CLITool: String, Equatable, Hashable, Sendable {
    case claude
    case antigravity
    case codex
    case gemini

    var shortName: String {
        switch self {
        case .claude: return "Claude"
        case .antigravity: return "Agy"
        case .codex: return "Codex"
        case .gemini: return "Gemini"
        }
    }

    var displayName: String {
        switch self {
        case .claude: return "Claude"
        case .antigravity: return "Antigravity"
        case .codex: return "Codex"
        case .gemini: return "Gemini"
        }
    }

    var iconName: String {
        switch self {
        case .claude: return "sparkles"
        case .antigravity: return "paperplane.fill"
        case .codex: return "chevron.left.forwardslash.chevron.right"
        case .gemini: return "sparkle"
        }
    }

    init?(sessionKind: SessionKind) {
        switch sessionKind {
        case .terminal: return nil
        case .claude: self = .claude
        case .antigravity: self = .antigravity
        }
    }
}

enum ProcessInspector {
    /// Inspects the foreground process group of a PTY master descriptor and returns
    /// the detected CLI tool if `claude`, `agy`, `codex`, or `gemini` is running.
    static func foregroundCLITool(ptyMasterFD fd: Int32) -> CLITool? {
        guard fd >= 0 else { return nil }
        let pgid = tcgetpgrp(fd)
        guard pgid > 0 else { return nil }

        if let tool = detectTool(forPID: pgid) {
            return tool
        }

        // Handle wrapper scripts or subshells in the same foreground process group.
        let groupPIDs = pidsInProcessGroup(pgid)
        for pid in groupPIDs.reversed() where pid != pgid && pid > 0 {
            if let tool = detectTool(forPID: pid) {
                return tool
            }
        }
        return nil
    }

    /// True when `/usr/bin/ssh` is in the PTY's foreground process group (remote tabs).
    static func foregroundRunsSSH(ptyMasterFD fd: Int32) -> Bool {
        guard fd >= 0 else { return false }
        let pgid = tcgetpgrp(fd)
        guard pgid > 0 else { return false }
        return ([pgid] + pidsInProcessGroup(pgid)).contains { processPath(forPID: $0) == "/usr/bin/ssh" }
    }

    static func detectTool(forPID pid: pid_t) -> CLITool? {
        let path = processPath(forPID: pid)
        let name = processName(forPID: pid)

        if let direct = matchDirectTool(executableName: name, executablePath: path) {
            return direct
        }

        if isNodeOrScriptRunner(executableName: name, executablePath: path) {
            let argv = processArguments(forPID: pid)
            return detectTool(executableName: name, executablePath: path, argv: argv)
        }

        return nil
    }

    /// Pure classification helper (also used by `--self-test`).
    static func detectTool(
        executableName: String?,
        executablePath: String?,
        argv: [String]
    ) -> CLITool? {
        if let direct = matchDirectTool(executableName: executableName, executablePath: executablePath) {
            return direct
        }

        if isNodeOrScriptRunner(executableName: executableName, executablePath: executablePath) {
            return matchNodeArguments(argv)
        }

        return nil
    }

    // MARK: - Matching Rules

    private static func matchDirectTool(executableName: String?, executablePath: String?) -> CLITool? {
        if let executablePath, !executablePath.isEmpty {
            let base = URL(fileURLWithPath: executablePath).lastPathComponent.lowercased()
            if let matched = matchBinaryBasename(base) {
                return matched
            }
        }
        if let executableName, !executableName.isEmpty {
            let trimmed = executableName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if let matched = matchBinaryBasename(trimmed) {
                return matched
            }
        }
        return nil
    }

    private static func matchBinaryBasename(_ lowerName: String) -> CLITool? {
        switch lowerName {
        case "claude", "claude-code":
            return .claude
        case "agy", "antigravity", "antigravity-cli":
            return .antigravity
        case "codex", "codex-cli":
            return .codex
        case "gemini", "gemini-cli":
            return .gemini
        default:
            if lowerName.hasPrefix("codex-") {
                return .codex
            }
            return nil
        }
    }

    private static func isNodeOrScriptRunner(executableName: String?, executablePath: String?) -> Bool {
        let candidates = [
            executablePath.map { URL(fileURLWithPath: $0).lastPathComponent.lowercased() },
            executableName?.lowercased()
        ].compactMap { $0 }

        for candidate in candidates {
            if candidate == "node" || candidate == "nodejs" || candidate == "bun" || candidate == "deno" {
                return true
            }
            if candidate.hasPrefix("node-") || candidate.hasPrefix("node.") {
                return true
            }
        }
        return false
    }

    private static func matchNodeArguments(_ argv: [String]) -> CLITool? {
        guard !argv.isEmpty else { return nil }

        // Check argv[0] in case the process name itself was set to a tool name.
        let arg0Base = URL(fileURLWithPath: argv[0]).lastPathComponent.lowercased()
        if let direct = matchBinaryBasename(arg0Base) {
            return direct
        }

        // Locate the script argument passed to node (skipping node runtime flags).
        let flagsWithSeparateValue: Set<String> = [
            "-r", "--require", "--loader", "--experimental-loader",
            "--import", "-C", "--conditions", "-e", "--eval",
            "-p", "--print", "--title", "--cpu-prof-dir", "--heap-prof-dir",
            "--diagnostic-dir", "--redirect-warnings"
        ]

        var index = 1
        var scriptCandidates: [String] = []
        while index < argv.count {
            let arg = argv[index]
            if arg == "--" {
                if index + 1 < argv.count {
                    scriptCandidates.append(argv[index + 1])
                }
                break
            }
            if arg.hasPrefix("-") {
                if flagsWithSeparateValue.contains(arg) {
                    index += 2
                } else {
                    index += 1
                }
                continue
            }

            scriptCandidates.append(arg)
            let base = URL(fileURLWithPath: arg).lastPathComponent.lowercased()
            // If launched via npx/npm, also inspect the following command token.
            if base == "npx" || base == "npm" || base == "pnpm" || base == "yarn" {
                index += 1
                continue
            }
            break
        }

        for candidate in scriptCandidates {
            if let tool = matchScriptPath(candidate) {
                return tool
            }
        }

        return nil
    }

    private static func matchScriptPath(_ arg: String) -> CLITool? {
        let lower = arg.lowercased()
        let components = lower.split(separator: "/").map(String.init)
        guard let last = components.last else { return nil }

        let stem: String
        if let dotIdx = last.lastIndex(of: ".") {
            let ext = String(last[last.index(after: dotIdx)...])
            if ["js", "mjs", "cjs", "ts", "mts", "cts"].contains(ext) {
                stem = String(last[..<dotIdx])
            } else {
                stem = last
            }
        } else {
            stem = last
        }

        if let direct = matchBinaryBasename(stem) {
            return direct
        }

        // Check scoped package / directory components, e.g.
        // /opt/homebrew/lib/node_modules/@openai/codex/bin/cli.js
        // /opt/homebrew/lib/node_modules/@anthropic-ai/claude-code/cli.js
        // /opt/homebrew/lib/node_modules/@google/gemini-cli/dist/index.js
        for component in components {
            if component == "codex" || component == "codex-cli" || component.hasPrefix("codex@") {
                return .codex
            }
            if component == "claude" || component == "claude-code" || component.hasPrefix("claude-code@") {
                return .claude
            }
            if component == "gemini" || component == "gemini-cli" || component.hasPrefix("gemini-cli@") {
                return .gemini
            }
            if component == "agy" || component == "antigravity" || component == "antigravity-cli" {
                return .antigravity
            }
        }

        return nil
    }

    // MARK: - Darwin Process Inspection

    private static func processPath(forPID pid: pid_t) -> String? {
        let bufferSize = Int(MAXPATHLEN) * 4
        var buffer = [CChar](repeating: 0, count: bufferSize)
        let length = proc_pidpath(pid, &buffer, UInt32(bufferSize))
        guard length > 0 else { return nil }
        return String(cString: buffer)
    }

    private static func processName(forPID pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 256)
        let length = proc_name(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return String(cString: buffer)
    }

    private static func pidsInProcessGroup(_ pgid: pid_t) -> [pid_t] {
        let initialBytes = proc_listpids(UInt32(PROC_PGRP_ONLY), UInt32(pgid), nil, 0)
        guard initialBytes > 0 else { return [] }

        let count = Int(initialBytes) / MemoryLayout<pid_t>.size + 8
        var pids = [pid_t](repeating: 0, count: count)
        let filledBytes = pids.withUnsafeMutableBytes { rawBuffer in
            proc_listpids(
                UInt32(PROC_PGRP_ONLY),
                UInt32(pgid),
                rawBuffer.baseAddress,
                Int32(rawBuffer.count)
            )
        }
        guard filledBytes > 0 else { return [] }
        let actualCount = min(count, Int(filledBytes) / MemoryLayout<pid_t>.size)
        return pids.prefix(actualCount).filter { $0 > 0 }
    }

    /// Reads `argv` for `pid` using `sysctl([CTL_KERN, KERN_PROCARGS2, pid])`.
    static func processArguments(forPID pid: pid_t) -> [String] {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size: Int = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size >= MemoryLayout<Int32>.size else {
            return []
        }

        // Add small headroom in case arguments grew slightly between calls.
        size = min(size + 1024, 1_048_576)
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0, size >= MemoryLayout<Int32>.size else {
            return []
        }

        return parseProcArgs2(buffer: buffer, size: size)
    }

    /// Parses raw `KERN_PROCARGS2` byte layout:
    /// `[Int32 argc][exec_path\0][\0 padding...][argv[0]\0]...[argv[argc-1]\0][envp...]`
    static func parseProcArgs2(buffer: [UInt8], size: Int) -> [String] {
        guard size >= MemoryLayout<Int32>.size, size <= buffer.count else { return [] }

        let argc = buffer.withUnsafeBytes { ptr -> Int32 in
            ptr.load(as: Int32.self)
        }
        guard argc > 0, argc < 4096 else { return [] }

        var offset = MemoryLayout<Int32>.size

        // Skip exec_path up to its terminating NUL.
        while offset < size && buffer[offset] != 0 {
            offset += 1
        }
        // Skip NUL padding bytes between exec_path and argv[0].
        while offset < size && buffer[offset] == 0 {
            offset += 1
        }

        var args: [String] = []
        args.reserveCapacity(Int(argc))

        while offset < size && args.count < Int(argc) {
            let start = offset
            while offset < size && buffer[offset] != 0 {
                offset += 1
            }
            if let str = String(bytes: buffer[start..<offset], encoding: .utf8) {
                args.append(str)
            }
            offset += 1 // Skip single NUL terminator between argv entries.
        }

        return args
    }
}
