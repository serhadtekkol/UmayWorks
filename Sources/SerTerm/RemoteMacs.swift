import AppKit
import Foundation
import os
import SwiftUI
import SystemConfiguration

// MARK: - Validation (host, user and paths are untrusted)

enum RemoteHostPolicy {
    /// Letters, digits, `.`, `_` and `-`; no leading `-` (ssh would read it as an option), at most 64.
    static func isValidUser(_ user: String) -> Bool {
        guard (1...64).contains(user.unicodeScalars.count), !user.hasPrefix("-") else { return false }
        return user.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || "._-".unicodeScalars.contains($0)) }
    }

    /// Lowercased, without the trailing dot Bonjour adds (`air.local.` → `air.local`).
    static func normalize(_ host: String) -> String {
        var h = host.trimmingCharacters(in: .whitespaces).lowercased()
        while h.hasSuffix(".") { h.removeLast() }
        return h
    }

    /// Allowed targets: names whose last label is `local`, private IPs (RFC 1918, link-local, ULA, Tailscale's 100.64/10),
    /// or hosts already in known_hosts. Anything starting with `-` or holding other characters is refused.
    static func isAllowedHost(_ host: String, isKnown: (String) -> Bool = knownHostsContains) -> Bool {
        guard !host.isEmpty, host.unicodeScalars.count <= 253, !host.hasPrefix("-"),
              host.unicodeScalars.allSatisfy({ $0.isASCII && (CharacterSet.alphanumerics.contains($0) || ".-:%".unicodeScalars.contains($0)) })
        else { return false }
        if let isPrivate = privateIP(host) { return isPrivate }
        guard !host.contains(":"), !host.contains("%") else { return false }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.allSatisfy({ !$0.isEmpty && !$0.hasPrefix("-") }) else { return false }
        if labels.count >= 2, labels.last?.lowercased() == "local" { return true }
        return isKnown(host)
    }

    /// nil when `s` is not an IP literal; otherwise whether it is in a private range.
    static func privateIP(_ s: String) -> Bool? {
        var v4 = in_addr()
        if inet_pton(AF_INET, s, &v4) == 1 {
            let b = withUnsafeBytes(of: v4) { Array($0) }
            // 100.64.0.0/10 (RFC 6598) is where Tailscale puts its peers; it is never routed on the internet.
            return b[0] == 10 || (b[0] == 172 && (16...31).contains(b[1])) || (b[0] == 192 && b[1] == 168) || (b[0] == 169 && b[1] == 254)
                || (b[0] == 100 && (64...127).contains(b[1]))
        }
        // A scope id (`fe80::1%en0`) is only meaningful on link-local addresses.
        let parts = s.split(separator: "%", maxSplits: 1, omittingEmptySubsequences: false)
        var v6 = in6_addr()
        guard inet_pton(AF_INET6, String(parts[0]), &v6) == 1 else { return nil }
        let b = withUnsafeBytes(of: v6) { Array($0) }
        let linkLocal = b[0] == 0xFE && (b[1] & 0xC0) == 0x80
        let ula = (b[0] & 0xFE) == 0xFC
        if parts.count == 2 {
            return linkLocal && !parts[1].isEmpty && parts[1].unicodeScalars.allSatisfy { $0.isASCII && CharacterSet.alphanumerics.contains($0) }
        }
        return linkLocal || ula
    }

    /// `ssh-keygen -F` also matches hashed known_hosts entries.
    static func knownHostsContains(_ host: String) -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/ssh-keygen")
        p.arguments = ["-F", host]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return false }
        p.waitUntilExit()
        return p.terminationStatus == 0
    }

    /// Rejects control and format characters (bidi overrides, zero-width) in text shown or used as a path.
    static func isPlainText(_ s: String) -> Bool {
        s.unicodeScalars.allSatisfy { ![.control, .format, .lineSeparator, .paragraphSeparator].contains($0.properties.generalCategory) }
    }
}

// MARK: - ssh invocations

struct RemoteTarget: Equatable, Sendable {
    enum Mode: String, Sendable, CaseIterable {
        case claude, claudeContinue, antigravity, antigravityContinue, shell

        /// Remote command run by `zsh -lic`; fixed words only (see RemoteSSH.remoteCommand).
        var command: String? {
            switch self {
            case .claude: return "claude"
            case .claudeContinue: return "claude --continue"
            case .antigravity: return "agy"
            case .antigravityContinue: return "agy --continue"
            case .shell: return nil
            }
        }
    }
    let user: String
    let host: String
    let directory: String
    let mode: Mode
    /// Claude modes add `--remote-control` (RemoteControlSetting); set when the tab opens.
    var remoteControl = false

    var name: String { (directory as NSString).lastPathComponent }
    var shortHost: String { host.hasSuffix(".local") ? String(host.dropLast(6)) : host }
}

struct RemoteProject: Equatable, Identifiable, Sendable {
    let path: String
    let lastUsed: Date
    var id: String { path }
    var name: String { (path as NSString).lastPathComponent }
}

enum RemoteSSH {
    static let log = Logger(subsystem: "com.serhad.serterm", category: "remote")
    static let ssh = "/usr/bin/ssh"
    static let noForwarding = ["-o", "ForwardAgent=no", "-o", "ForwardX11=no", "-o", "ClearAllForwardings=yes"]
    static let strict = ["-o", "StrictHostKeyChecking=yes"]
    /// ssh expands `~`; `%C` hashes host, user and port. ~/.ssh/config is never touched.
    static let controlPath = "ControlPath=~/.ssh/umayworks-%C"

    /// Listing reuses a running master (ControlMaster=no) but never starts one: a backgrounded
    /// ControlPersist master would inherit the output pipe and keep it open for 10 minutes.
    static func listArguments(user: String, host: String) -> [String] {
        ["-o", "BatchMode=yes", "-o", "ConnectTimeout=5", "-T"] + strict + noForwarding
            + ["-o", "ControlMaster=no", "-o", controlPath, "--", "\(user)@\(host)", "/bin/sh -s"]
    }

    static func sessionArguments(_ t: RemoteTarget) -> [String] {
        ["-t"] + strict + noForwarding
            + ["-o", "ControlMaster=auto", "-o", controlPath, "-o", "ControlPersist=10m", "-o", "ConnectTimeout=10",
               "--", "\(t.user)@\(t.host)", remoteCommand(directory: t.directory, mode: t.mode, remoteControl: t.remoteControl)]
    }

    /// The remote login shell (zsh, bash, fish or tcsh) parses this string, so the single-quoted body holds
    /// no `'`, `!` or `\`, and the folder travels as base64 (`[A-Za-z0-9+/=]` only).
    static func remoteCommand(directory: String, mode: RemoteTarget.Mode, remoteControl: Bool = false) -> String {
        let b64 = Data(directory.utf8).base64EncodedString()
        let isClaude = mode == .claude || mode == .claudeContinue
        // No session name: the folder name is untrusted text; Claude names it after the remote host.
        let command = mode.command.map { isClaude && remoteControl ? $0 + " --remote-control" : $0 }
        let run = command.map { "exec /bin/zsh -lic \"\($0); exec /bin/zsh -l\"" } ?? "exec /bin/zsh -l"
        // Over SSH the login Keychain is locked, so Claude cannot read its sign-in and asks to log in again.
        let unlock = isClaude ? keychainUnlock : ""
        return "/bin/sh -c 'd=$(printf %s \(b64) | /usr/bin/base64 -D) || exit 1; cd -- \"$d\" || exit 1; \(unlock)\(run)'"
    }

    /// Asks for the remote Mac's login password only while its Keychain is locked (exit 36 over SSH).
    /// No `!` here: tcsh expands it even inside single quotes.
    static let keychainUnlock = "/usr/bin/security show-keychain-info login.keychain-db >/dev/null 2>&1 || { "
        + "echo \"Claude girişi için bu Mac’in Anahtar Zinciri kilidi açılıyor (giriş şifresi):\"; "
        + "/usr/bin/security unlock-keychain login.keychain-db; }; "

    /// Fixed local wrapper; the ssh arguments arrive as `"$@"`, never through a shell string.
    /// Exit 255 offers a reconnect, except when the host key changed or is unknown.
    static let sessionWrapper = """
    log=$(/usr/bin/mktemp -t umayworks-ssh) || exit 1
    trap '/bin/rm -f "$log"' EXIT
    while :; do
      : > "$log"
      /usr/bin/ssh -E "$log" "$@"
      rc=$?
      [ "$rc" -eq 255 ] || exit "$rc"
      /bin/cat "$log"
      if /usr/bin/grep -q "IDENTIFICATION HAS CHANGED" "$log"; then
        printf '\\n\\033[1;31mSunucu anahtarı değişmiş.\\033[0m Bu bir saldırı belirtisi olabilir; yeniden bağlanılmayacak.\\n'
        printf 'Nedenini biliyorsanız (Mac yeniden kuruldu vb.) eski anahtarı known_hosts dosyasından kendiniz silin.\\n'
        printf 'Kapatmak için Enter. '
        read -r _
        exit 255
      fi
      if /usr/bin/grep -q "Host key verification failed" "$log"; then
        printf '\\nBu Mac henüz tanınmıyor. Önce Uzak Mac listesinde "Anahtarı kur" düğmesini kullanın.\\nKapatmak için Enter. '
        read -r _
        exit 255
      fi
      printf '\\nBağlantı kurulamadı ya da koptu. Yeniden bağlan: Enter (kapatmak için Ctrl-D) '
      read -r _ || exit 255
    done
    """

    /// Key setup: the user confirms the host key and types the password in the tab (TOFU happens only here).
    static let setupWrapper = """
    k="$HOME/.ssh/id_ed25519"
    printf "Bağlanılacak hesap: %s\\nİstenen şifre, karşı Mac'teki bu kullanıcının şifresidir.\\n\\n" "$1"
    if [ ! -f "$k" ]; then
      /usr/bin/ssh-keygen -t ed25519 -f "$k" || exit 1
    fi
    /usr/bin/ssh-copy-id -i "$k.pub" -o ForwardAgent=no -o ForwardX11=no -o ClearAllForwardings=yes -- "$1"
    if [ $? -eq 0 ]; then
      # A passphrase is asked once more and kept in the Keychain, so listing (BatchMode) can use the key.
      /usr/bin/ssh-add --apple-use-keychain "$k"
      printf "\\nAnahtar kuruldu. Artık listeden şifresiz bağlanabilirsiniz.\\n"
    else
      printf "\\nAnahtar kurulamadı. Şifre reddedildiyse kullanıcı adını kontrol edin: karşı Mac'teki kullanıcı adı gerekir.\\n"
    fi
    printf "Kapatmak için Enter. "
    read -r _
    """

    static func sessionLaunchSpec(_ t: RemoteTarget) -> ShellLaunchSpec {
        ensureSSHDirectory()
        return ShellLaunchSpec(executable: "/bin/sh", arguments: ["-c", sessionWrapper, "umayworks-ssh"] + sessionArguments(t),
                               workingDirectory: FileManager.userHome.path, environment: Launcher.shellEnvironment())
    }

    static func setupLaunchSpec(user: String, host: String) -> ShellLaunchSpec {
        ensureSSHDirectory()
        return ShellLaunchSpec(executable: "/bin/sh", arguments: ["-c", setupWrapper, "umayworks-setup", "\(user)@\(host)"],
                               workingDirectory: FileManager.userHome.path, environment: Launcher.shellEnvironment())
    }

    /// The control socket cannot bind without ~/.ssh.
    static func ensureSSHDirectory() {
        let dir = FileManager.userHome.appendingPathComponent(".ssh")
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        }
    }

    /// Runs remotely via `sh -s`. Prints `mtime<TAB>path` for existing folders: keys of `projects` in
    /// ~/.claude.json only (the rest of that file holds account data), else the `cwd` of the newest session file.
    static let listScript = #"""
    emit() {
      [ -d "$1" ] || return 0
      e=$(printf %s "$1" | tr -c 'A-Za-z0-9' '-')
      m=$(stat -f %m "$HOME/.claude/projects/$e" 2>/dev/null || stat -f %m "$1" 2>/dev/null || echo 0)
      printf '%s\t%s\n' "$m" "$1"
    }
    found=0
    if [ -f "$HOME/.claude.json" ] && command -v plutil >/dev/null 2>&1; then
      keys=$(plutil -extract projects raw -o - "$HOME/.claude.json" 2>/dev/null) && {
        while IFS= read -r p; do
          case "$p" in /*) emit "$p"; found=1 ;; esac
        done <<EOF
    $keys
    EOF
      }
    fi
    if [ "$found" = 0 ]; then
      for d in "$HOME"/.claude/projects/*/; do
        [ -d "$d" ] || continue
        j=$(ls -t "$d"*.jsonl 2>/dev/null | head -n 1)
        [ -n "$j" ] || continue
        p=$(grep -m 1 -o '"cwd":"[^"]*"' "$j" | head -n 1 | sed 's/^"cwd":"//; s/"$//')
        case "$p" in /*) emit "$p" ;; esac
      done
    fi
    exit 0
    """#

    /// Pure: `mtime<TAB>path` lines to projects, newest first. Drops relative paths, control/bidi characters and duplicates.
    static func parseProjectList(_ output: String) -> [RemoteProject] {
        var newest: [String: Double] = [:]
        for line in output.split(separator: "\n", omittingEmptySubsequences: true) {
            let parts = line.split(separator: "\t", maxSplits: 1)
            guard parts.count == 2, let mtime = Double(parts[0]) else { continue }
            var path = String(parts[1])
            while path.count > 1 && path.hasSuffix("/") { path.removeLast() }
            guard path.hasPrefix("/"), RemoteHostPolicy.isPlainText(path) else { continue }
            newest[path] = max(newest[path] ?? 0, mtime)
        }
        return newest
            .map { RemoteProject(path: $0.key, lastUsed: Date(timeIntervalSince1970: $0.value)) }
            .sorted { ($0.lastUsed, $1.path) > ($1.lastUsed, $0.path) }
    }

    enum ListResult: Equatable {
        case projects([RemoteProject])
        case noProjects, needsSetup, unreachable, hostKeyChanged
        case failed

        var message: String {
            switch self {
            case .projects: return ""
            case .noProjects: return "Bu Mac'te Claude projesi yok"
            case .needsSetup: return "Bağlantı kurulmadı / Anahtarı kur (kullanıcı adı karşı Mac'teki ad mı? Anahtarın parolası varsa Anahtarı kur'u bir kez daha çalıştırın.)"
            case .unreachable: return "Ulaşılamıyor (Mac açık mı? Sistem Ayarları › Gizlilik ve Güvenlik › Yerel Ağ'da UmayWorks izinli mi?)"
            case .hostKeyChanged: return "Sunucu anahtarı değişmiş"
            case .failed: return "Bağlantı hatası"
            }
        }

        /// For os_log; never includes paths.
        var logLabel: String {
            if case .projects(let p) = self { return "ok(\(p.count))" }
            return "\(self)"
        }
    }

    static func classify(exitCode: Int32, stdout: String, stderr: String) -> ListResult {
        if exitCode == 0 {
            let list = parseProjectList(stdout)
            return list.isEmpty ? .noProjects : .projects(list)
        }
        if stderr.contains("IDENTIFICATION HAS CHANGED") { return .hostKeyChanged }
        if ["Permission denied", "Host key verification failed", "No more authentication methods"].contains(where: stderr.contains) {
            return .needsSetup
        }
        if ["timed out", "No route to host", "Could not resolve", "Connection refused", "Network is unreachable",
            "Host is down", "Name or service not known", "nodename nor servname"].contains(where: stderr.contains) {
            return .unreachable
        }
        return .failed
    }

    /// Lists the Claude projects on `host`. Off the main thread; killed after 20 s.
    static func fetchProjects(user: String, host: String) async -> ListResult {
        ensureSSHDirectory()
        await loadKeychainKeys()
        let result: ListResult = await Task.detached(priority: .userInitiated) {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: ssh)
            p.arguments = listArguments(user: user, host: host)
            let input = Pipe(), output = Pipe()
            // stderr goes to an unlinked temp file, so a chatty ssh can never block on a full pipe.
            let errURL = FileManager.default.temporaryDirectory.appendingPathComponent("umayworks-ssh-\(UUID().uuidString)")
            guard FileManager.default.createFile(atPath: errURL.path, contents: nil),
                  let errors = try? FileHandle(forUpdating: errURL) else { return ListResult.failed }
            try? FileManager.default.removeItem(at: errURL)
            defer { try? errors.close() }
            p.standardInput = input
            p.standardOutput = output
            p.standardError = errors
            guard (try? p.run()) != nil else { return ListResult.failed }
            input.fileHandleForWriting.write(Data(listScript.utf8))
            try? input.fileHandleForWriting.close()
            let killer = DispatchWorkItem { if p.isRunning { p.terminate() } }
            DispatchQueue.global().asyncAfter(deadline: .now() + 20, execute: killer)
            let outData = output.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            killer.cancel()
            try? errors.seek(toOffset: 0)
            let errData = (try? errors.readToEnd()) ?? Data()
            return classify(exitCode: p.terminationStatus, stdout: String(decoding: outData, as: UTF8.self),
                            stderr: String(decoding: errData, as: UTF8.self))
        }.value
        log.notice("list \(host, privacy: .public): \(result.logLabel, privacy: .public)")
        return result
    }

    /// Passphrase-protected keys stored by `ssh-add --apple-use-keychain` (key setup) go into the agent;
    /// BatchMode cannot ask for a passphrase. Never prompts. Runs once per launch.
    private static let keychainLoad = Task.detached(priority: .utility) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/ssh-add")
        p.arguments = ["-q", "--apple-load-keychain"]
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return }
        p.waitUntilExit()
    }

    static func loadKeychainKeys() async { await keychainLoad.value }

    /// TCP connect to port 22 within 3 s; the host must already be allowed (RemoteHostPolicy).
    static func isPortOpen(host: String) async -> Bool {
        await Task.detached(priority: .utility) {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/nc")
            p.arguments = ["-z", "-G", "3", "--", host, "22"]
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            guard (try? p.run()) != nil else { return false }
            p.waitUntilExit()
            return p.terminationStatus == 0
        }.value
    }

    /// `launchctl print` exits 0 only while sshd is loaded, i.e. Remote Login is on.
    static func isRemoteLoginOn() async -> Bool {
        await Task.detached(priority: .utility) {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
            p.arguments = ["print", "system/com.openssh.sshd"]
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            guard (try? p.run()) != nil else { return false }
            p.waitUntilExit()
            return p.terminationStatus == 0
        }.value
    }
}

// MARK: - Model (Bonjour discovery, per-host user, listing state)

@MainActor
final class RemoteMacsModel: NSObject, ObservableObject, NetServiceBrowserDelegate, NetServiceDelegate {
    struct Mac: Identifiable, Equatable {
        let host: String
        var title: String
        var id: String { host }
    }

    enum HostState: Equatable { case idle, loading, done(RemoteSSH.ListResult) }

    /// Shared so fetched project lists survive the dashboard being torn down on tab switches.
    static let shared = RemoteMacsModel()
    static let usersKey = "serterm.remoteUsers"
    static let manualKey = "serterm.remoteManualHosts"

    @Published private(set) var discovered: [Mac] = []
    @Published private(set) var manual: [String] = UserDefaults.standard.stringArray(forKey: manualKey) ?? []
    @Published private(set) var states: [String: HostState] = [:]
    @Published private(set) var remoteLoginOn: Bool?
    /// Port 22 probe results for hosts Bonjour does not see (Tailscale IPs, other subnets).
    @Published private(set) var probed: [String: Bool] = [:]

    private var browser: NetServiceBrowser?
    /// start()/stop() pairs from the dashboard section and the sidebar; browsing runs while any is visible.
    private var viewers = 0
    private var probeTimer: Timer?
    private var resolving: [NetService] = []
    private let localHost: String? = SCDynamicStoreCopyLocalHostName(nil).map { RemoteHostPolicy.normalize("\($0 as String).local") }

    var macs: [Mac] {
        var seen = Set(discovered.map(\.host))
        return discovered + manual.filter { seen.insert($0).inserted }.map { Mac(host: $0, title: $0) }
    }

    func start() {
        viewers += 1
        Task { remoteLoginOn = await RemoteSSH.isRemoteLoginOn() }
        guard browser == nil else { return }
        let b = NetServiceBrowser()
        b.delegate = self
        b.searchForServices(ofType: "_ssh._tcp.", inDomain: "local.")
        browser = b
        probeManual()
        probeTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.probeManual() }
        }
    }

    func stop() {
        viewers = max(0, viewers - 1)
        guard viewers == 0 else { return }
        browser?.stop()
        browser = nil
        resolving.forEach { $0.stop() }
        resolving = []
        probeTimer?.invalidate()
        probeTimer = nil
    }

    /// Green dot: Bonjour sees the Mac's ssh service, or its port 22 answered the last probe.
    func isReachable(_ host: String) -> Bool {
        discovered.contains { $0.host == host } || probed[host] == true
    }

    private func probeManual() {
        for host in manual where !discovered.contains(where: { $0.host == host }) && RemoteHostPolicy.isAllowedHost(host) {
            Task { probed[host] = await RemoteSSH.isPortOpen(host: host) }
        }
    }

    func user(for host: String) -> String {
        (UserDefaults.standard.dictionary(forKey: Self.usersKey) as? [String: String])?[host] ?? NSUserName()
    }

    func setUser(_ user: String, for host: String) {
        var all = UserDefaults.standard.dictionary(forKey: Self.usersKey) as? [String: String] ?? [:]
        all[host] = user
        UserDefaults.standard.set(all, forKey: Self.usersKey)
        objectWillChange.send()
    }

    /// Returns false when the host is not allowed (see RemoteHostPolicy.isAllowedHost).
    func addManual(_ raw: String) -> Bool {
        let host = RemoteHostPolicy.normalize(raw)
        guard RemoteHostPolicy.isAllowedHost(host), host != localHost else { return false }
        if !manual.contains(host) {
            manual.append(host)
            UserDefaults.standard.set(manual, forKey: Self.manualKey)
            Task { probed[host] = await RemoteSSH.isPortOpen(host: host) }
        }
        return true
    }

    func removeManual(_ host: String) {
        manual.removeAll { $0 == host }
        UserDefaults.standard.set(manual, forKey: Self.manualKey)
    }

    func refresh(_ host: String) {
        let user = user(for: host)
        guard RemoteHostPolicy.isValidUser(user), RemoteHostPolicy.isAllowedHost(host) else {
            states[host] = .done(.failed)
            return
        }
        states[host] = .loading
        Task { states[host] = .done(await RemoteSSH.fetchProjects(user: user, host: host)) }
    }

    // NetService callbacks arrive on the main run loop, where the browser was scheduled.
    nonisolated func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
        MainActor.assumeIsolated {
            service.delegate = self
            resolving.append(service)
            service.resolve(withTimeout: 5)
        }
    }

    nonisolated func netServiceBrowser(_ browser: NetServiceBrowser, didRemove service: NetService, moreComing: Bool) {
        MainActor.assumeIsolated {
            discovered.removeAll { $0.title == service.name }
        }
    }

    nonisolated func netServiceDidResolveAddress(_ sender: NetService) {
        MainActor.assumeIsolated {
            resolving.removeAll { $0 === sender }
            guard let name = sender.hostName else { return }
            let host = RemoteHostPolicy.normalize(name)
            guard host != localHost, RemoteHostPolicy.isAllowedHost(host, isKnown: { _ in false }),
                  !discovered.contains(where: { $0.host == host }) else { return }
            let title = RemoteHostPolicy.isPlainText(sender.name) ? sender.name : host
            discovered.append(Mac(host: host, title: title))
            discovered.sort { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        }
    }

    nonisolated func netService(_ sender: NetService, didNotResolve errorDict: [String: NSNumber]) {
        MainActor.assumeIsolated { resolving.removeAll { $0 === sender } }
    }
}

// MARK: - View (Dashboard section)

struct RemoteMacsSection: View {
    @ObservedObject private var model = RemoteMacsModel.shared
    @AppStorage(AIToolSettings.key) private var disabledTools = ""
    let onOpen: (RemoteTarget) -> Void
    let onSetup: (_ user: String, _ host: String) -> Void

    @ViewState private var manualHost = ""
    @ViewState private var manualError = false
    @ViewState private var setupHost: String?
    /// Collapsed by default; Bonjour browses only while the section is open and on screen.
    @AppStorage("serterm.remoteExpanded") private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Button {
                    expanded.toggle()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                            .rotationEffect(.degrees(expanded ? 90 : 0))
                        Text("Uzak Mac'ler").font(.system(size: 20, weight: .bold))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(expanded ? "Uzak Mac'leri gizle" : "Uzak Mac'leri göster")
                Spacer()
                if expanded {
                    TextField("ad.local ya da 100.x IP", text: $manualHost)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 170)
                        .onSubmit(addManual)
                    Button("Ekle", action: addManual).disabled(manualHost.isEmpty)
                }
            }
            if expanded { content }
        }
        .onAppear { if expanded { model.start() } }
        .onDisappear { model.stop() }
        .onChange(of: expanded) { _, open in open ? model.start() : model.stop() }
        .alert("Anahtarı kur", isPresented: Binding(get: { setupHost != nil }, set: { if !$0 { setupHost = nil } })) {
            Button("Devam") {
                if let host = setupHost { onSetup(model.user(for: host), host) }
                setupHost = nil
            }
            Button("Vazgeç", role: .cancel) { setupHost = nil }
        } message: {
            Text("\(setupHost.map { "\(model.user(for: $0))@\($0)" } ?? "") hesabına bağlanılacak. Kullanıcı adı karşı Mac'teki ad olmalı.\n\nŞifrenizi yalnızca kendi Mac'iniz olduğundan eminseniz girin. Yeni sekmede sunucu anahtarını onaylamanız ve o Mac'in şifresini bir kez girmeniz istenecek.")
        }
    }

    @ViewBuilder
    private var content: some View {
            if manualError {
                Text("Yalnızca .local adları, yerel ağ ya da Tailscale (100.x) IP'leri veya known_hosts'taki sunucular eklenebilir.")
                    .font(.system(size: 11)).foregroundStyle(.orange)
            }
            thisMacRow
            if model.macs.isEmpty {
                Text("Aynı ağda Uzaktan Giriş'i açık bir Mac bulunamadı.")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
            }
            ForEach(model.macs) { mac in
                hostCard(mac)
            }
    }

    private var thisMacRow: some View {
        HStack(spacing: 8) {
            Circle().fill(model.remoteLoginOn == true ? Color.green : Color.secondary.opacity(0.5)).frame(width: 7, height: 7)
            Text(model.remoteLoginOn == nil ? "Bu Mac: Uzaktan Giriş kontrol ediliyor…"
                 : "Bu Mac: Uzaktan Giriş \(model.remoteLoginOn == true ? "açık" : "kapalı")")
                .font(.system(size: 12)).foregroundStyle(.secondary)
            if model.remoteLoginOn == false {
                Button("Paylaşma ayarlarını aç") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.Sharing-Settings.extension") {
                        NSWorkspace.shared.open(url)
                    }
                }
                .controlSize(.small)
                .help("Diğer Mac'lerin bu Mac'e bağlanması için Uzaktan Giriş'i kendiniz açın.")
            }
        }
    }

    private func hostCard(_ mac: RemoteMacsModel.Mac) -> some View {
        let user = Binding(get: { model.user(for: mac.host) }, set: { model.setUser($0, for: mac.host) })
        let userValid = RemoteHostPolicy.isValidUser(user.wrappedValue)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Circle().fill(model.isReachable(mac.host) ? Color.green : Color.secondary.opacity(0.4)).frame(width: 7, height: 7)
                    .help(model.isReachable(mac.host) ? "Ağda görünüyor" : "Şu an ulaşılamıyor")
                Image(systemName: "network").foregroundStyle(.secondary)
                Text(mac.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                if mac.title != mac.host {
                    Text(mac.host).font(.system(size: 11)).foregroundStyle(.tertiary).lineLimit(1)
                }
                Spacer()
                TextField("Kullanıcı", text: user)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 120)
                    .foregroundStyle(userValid ? Color.primary : Color.orange)
                    .help("Bu Mac'teki kullanıcı adı")
                Button("Projeleri getir") { model.refresh(mac.host) }
                    .disabled(!userValid || model.states[mac.host] == .loading)
                Button("Anahtarı kur") { setupHost = mac.host }
                    .disabled(!userValid)
                if model.manual.contains(mac.host) {
                    Button { model.removeManual(mac.host) } label: { Image(systemName: "xmark") }
                        .buttonStyle(.borderless)
                        .help("Listeden kaldır")
                }
            }
            switch model.states[mac.host] ?? .idle {
            case .idle:
                EmptyView()
            case .loading:
                ProgressView().controlSize(.small)
            case .done(.projects(let projects)):
                ForEach(projects) { project in
                    projectRow(project, user: user.wrappedValue, host: mac.host)
                }
            case .done(let other):
                Text(other.message)
                    .font(.system(size: 12))
                    .foregroundStyle(other == .noProjects ? Color.secondary : Color.orange)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.04)))
    }

    private func projectRow(_ project: RemoteProject, user: String, host: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "folder").foregroundStyle(.secondary).frame(width: 16)
            Text(project.name).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
            Text(project.path).font(.system(size: 11)).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.middle)
            Spacer()
            Text(ProjectScanner.relativeModifiedString(for: project.lastUsed)).font(.system(size: 11)).foregroundStyle(.tertiary)
            if AIToolSettings.isEnabled(.claude, disabled: disabledTools) {
                Button("Claude ile başlat") { onOpen(RemoteTarget(user: user, host: host, directory: project.path, mode: .claude)) }
                    .controlSize(.small)
            }
            if AIToolSettings.isEnabled(.antigravity, disabled: disabledTools) {
                Button("Antigravity") { onOpen(RemoteTarget(user: user, host: host, directory: project.path, mode: .antigravity)) }
                    .controlSize(.small)
            }
            Button("Terminal") { onOpen(RemoteTarget(user: user, host: host, directory: project.path, mode: .shell)) }
                .controlSize(.small)
        }
    }

    private func addManual() {
        manualError = !model.addManual(manualHost)
        if !manualError { manualHost = "" }
    }
}

// MARK: - Sidebar: "Bu Mac" / remote Mac tabs

/// Tab strip above the sidebar's project list. Empty `selection` is this Mac.
struct SidebarHostTabs: View {
    @ObservedObject private var model = RemoteMacsModel.shared
    @Binding var selection: String
    let accentColor: Color

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                tab(id: "", title: "Bu Mac", icon: "desktopcomputer", dot: nil)
                ForEach(model.macs) { mac in
                    tab(id: mac.host, title: mac.title == mac.host ? Self.shortHost(mac.host) : mac.title,
                        icon: nil, dot: model.isReachable(mac.host))
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        }
        .onAppear { model.start() }
        .onDisappear { model.stop() }
    }

    static func shortHost(_ host: String) -> String {
        host.hasSuffix(".local") ? String(host.dropLast(6)) : host
    }

    private func tab(id: String, title: String, icon: String?, dot: Bool?) -> some View {
        let active = selection == id
        return Button {
            selection = id
        } label: {
            HStack(spacing: 5) {
                if let dot {
                    Circle().fill(dot ? Color.green : Color.secondary.opacity(0.45)).frame(width: 6, height: 6)
                }
                if let icon { Image(systemName: icon).font(.system(size: 10, weight: .medium)) }
                Text(title).lineLimit(1)
            }
            .font(.system(size: 11.5, weight: active ? .semibold : .regular))
            .foregroundStyle(active ? Color.primary : Color.secondary)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(Capsule().fill(active ? accentColor.opacity(0.22) : Color.primary.opacity(0.05)))
            .overlay(Capsule().strokeBorder(active ? accentColor.opacity(0.8) : .clear, lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(dot == nil ? "Bu Mac'in projeleri" : (dot == true ? "Ağda görünüyor" : "Şu an ulaşılamıyor"))
        .accessibilityLabel(title + (dot == true ? ", bağlanılabilir" : ""))
        .accessibilityAddTraits(active ? [.isButton, .isSelected] : .isButton)
    }
}

/// One remote Mac's projects in the sidebar. `openKeys` holds `host|folder` of open remote tabs,
/// `selectedKey` the one in the selected tab.
struct SidebarRemoteProjects: View {
    @ObservedObject private var model = RemoteMacsModel.shared
    @AppStorage(AIToolSettings.key) private var disabledTools = ""
    @ViewState private var query = ""
    let host: String
    let openKeys: Set<String>
    let selectedKey: String?
    let accentColor: Color
    let onOpen: (RemoteTarget) -> Void

    var body: some View {
        let user = model.user(for: host)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Circle().fill(model.isReachable(host) ? Color.green : Color.secondary.opacity(0.45)).frame(width: 7, height: 7)
                Text(model.macs.first { $0.host == host }?.title ?? host)
                    .font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Spacer()
                Button {
                    model.refresh(host)
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(SubtleIconButtonStyle())
                .disabled(model.states[host] == .loading)
                .help("Projeleri yenile")
            }
            Text("\(user)@\(host)").font(.system(size: 10.5)).foregroundStyle(.tertiary).lineLimit(1)
                .padding(.bottom, 8)
            TextField("Proje ara…", text: $query)
                .textFieldStyle(.roundedBorder)
                .controlSize(.small)
                .padding(.bottom, 8)
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    switch model.states[host] ?? .idle {
                    case .idle:
                        EmptyView()
                    case .loading:
                        ProgressView().controlSize(.small).padding(12)
                    case .done(.projects(let projects)):
                        let shown = Self.filter(projects, query: query)
                        if shown.isEmpty {
                            Text("Eşleşen proje yok").font(.system(size: 11.5)).foregroundStyle(.secondary).padding(12)
                        }
                        ForEach(shown) { project in
                            let key = "\(host)|\(project.path)"
                            RemoteProjectRow(
                                project: project, isOpen: openKeys.contains(key), isSelected: selectedKey == key,
                                accentColor: accentColor,
                                claudeOn: AIToolSettings.isEnabled(.claude, disabled: disabledTools),
                                agyOn: AIToolSettings.isEnabled(.antigravity, disabled: disabledTools),
                                onOpen: { onOpen(RemoteTarget(user: user, host: host, directory: project.path, mode: $0)) }
                            )
                        }
                    case .done(let other):
                        Text(other.message + (other == .needsSetup ? "\nAna ekrandaki Uzak Mac'ler bölümünden kurulabilir." : ""))
                            .font(.system(size: 11.5))
                            .foregroundStyle(other == .noProjects ? Color.secondary : Color.orange)
                            .padding(12)
                    }
                }
                .padding(.vertical, 6)
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .frame(maxHeight: .infinity, alignment: .top)
        .onAppear { if model.states[host] == nil { model.refresh(host) } }
        .onChange(of: host) { _, h in
            query = ""
            if model.states[h] == nil { model.refresh(h) }
        }
    }

    /// Case- and diacritic-insensitive match on folder name or full path.
    static func filter(_ projects: [RemoteProject], query: String) -> [RemoteProject] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return projects }
        return projects.filter { $0.path.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }
}

private struct RemoteProjectRow: View {
    let project: RemoteProject
    let isOpen: Bool
    let isSelected: Bool
    let accentColor: Color
    let claudeOn: Bool
    let agyOn: Bool
    let onOpen: (RemoteTarget.Mode) -> Void
    @ViewState private var hovered = false
    @ViewState private var popoverFor: RemoteTarget.Mode?

    var body: some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 1)
                .fill(isOpen ? accentColor.opacity(isSelected ? 1 : 0.55) : .clear)
                .frame(width: isSelected ? 3 : 2, height: 18)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(project.name).font(.system(size: 12.5, weight: isSelected ? .semibold : .medium)).lineLimit(1)
                    if isOpen {
                        Text(isSelected ? "aktif" : "açık").font(.system(size: 9.5, weight: .semibold)).foregroundStyle(accentColor)
                    }
                }
                Text(ProjectScanner.relativeModifiedString(for: project.lastUsed))
                    .font(.system(size: 10.5)).foregroundStyle(.tertiary)
            }
            Spacer(minLength: 4)
            HStack(spacing: 2) {
                Button { onOpen(.shell) } label: {
                    Image(systemName: "terminal").font(.system(size: 10.5, weight: .medium)).frame(width: 22, height: 22)
                }
                .buttonStyle(ActionChipButtonStyle(tint: .primary))
                .help("Terminalde aç")
                .accessibilityLabel("Terminalde aç: \(project.name)")
                if claudeOn { toolButton(.claude, .claudeContinue, tool: .claude, tint: SessionBadgeStyle.claudeColor) }
                if agyOn { toolButton(.antigravity, .antigravityContinue, tool: .antigravity, tint: SessionBadgeStyle.antigravityColor) }
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 6).fill(isSelected ? accentColor.opacity(0.14) : Color.primary.opacity(hovered ? 0.06 : 0)))
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .onTapGesture(count: 2) { if claudeOn { onOpen(.claude) } else { onOpen(.shell) } }
        .help(project.path)
        .contextMenu {
            if claudeOn {
                Button("Claude ile başlat") { onOpen(.claude) }
                Button("Claude: son konuşmaya devam et") { onOpen(.claudeContinue) }
            }
            if agyOn {
                Button("Antigravity ile başlat") { onOpen(.antigravity) }
                Button("Antigravity: son konuşmaya devam et") { onOpen(.antigravityContinue) }
            }
            Button("Terminalde aç") { onOpen(.shell) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(project.name + (isSelected ? ", aktif sekme" : isOpen ? ", açık" : ""))
    }

    /// Click opens a small menu: new session or continue the folder's last conversation.
    private func toolButton(_ fresh: RemoteTarget.Mode, _ resume: RemoteTarget.Mode, tool: CLITool, tint: Color) -> some View {
        Button { popoverFor = fresh } label: {
            ToolLogoView(tool: tool, size: 12.5, fallbackWeight: .medium, fallbackScale: 0.85).frame(width: 22, height: 22)
        }
        .buttonStyle(ActionChipButtonStyle(tint: tint, tintAtRest: true))
        .help("\(tool.displayName) ile başlat")
        .accessibilityLabel("\(tool.displayName) ile başlat: \(project.name)")
        .popover(isPresented: Binding(get: { popoverFor == fresh }, set: { if !$0 { popoverFor = nil } }), arrowEdge: .leading) {
            VStack(alignment: .leading, spacing: 6) {
                Text("\(tool.displayName) · \(project.name)").font(.system(size: 12, weight: .semibold))
                Button("Son konuşmaya devam et") { popoverFor = nil; onOpen(resume) }
                    .buttonStyle(.borderedProminent)
                Button("Yeni oturum") { popoverFor = nil; onOpen(fresh) }
                if tool == .claude { RemoteControlToggle() }
            }
            .padding(12)
        }
    }
}

/// Shared "Telefondan izle" switch for the Claude launch popovers (local and remote).
struct RemoteControlToggle: View {
    @AppStorage(RemoteControlSetting.key) private var on = false

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Toggle("Telefondan izle (Remote Control)", isOn: $on)
                .toggleStyle(.switch)
                .controlSize(.mini)
                .font(.system(size: 11.5))
            Text("Claude uygulaması ve claude.ai/code'da görünür; oradan yazabilirsiniz. claude.ai hesabı gerekir.")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 4)
        .help("Claude oturumları --remote-control ile başlar. Konuşma, Anthropic sunucularında da saklanır.")
    }
}
