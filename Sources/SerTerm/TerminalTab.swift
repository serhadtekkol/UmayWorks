import AppKit
import Combine
import Darwin
import SwiftTerm
import SwiftUI

final class TerminalPaddedHostView: NSView {
    let terminalView: LocalProcessTerminalView

    init(terminalView: LocalProcessTerminalView) {
        self.terminalView = terminalView
        super.init(frame: .zero)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false

        terminalView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(terminalView)

        NSLayoutConstraint.activate([
            terminalView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            terminalView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            terminalView.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            terminalView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        window?.makeFirstResponder(terminalView)
    }

    func applyBackground(_ color: NSColor) {
        layer?.backgroundColor = color.cgColor
    }
}

@MainActor
final class TerminalTab: Identifiable, ObservableObject, LocalProcessTerminalViewDelegate {
    let id = UUID()
    let projectName: String?
    let initialDirectory: String
    let sessionKind: SessionKind
    let subtitle: String?
    /// Set when this tab runs ssh to another Mac; ⌘T reopens the same host and folder.
    let remote: RemoteTarget?

    @Published var title: String
    @Published var currentDirectory: String
    @Published var isRunning: Bool = true
    @Published var lastExitCode: Int32?
    @Published var activeCLITool: CLITool?
    /// Remote tab whose foreground process group currently runs ssh (polled from the process, not the screen).
    @Published var remoteConnected = false

    let terminalView: LocalProcessTerminalView
    let hostView: TerminalPaddedHostView
    let outputClock = OutputClock()
    /// Strong ref: `terminalDelegate` is weak.
    private let clipboardGuard: ClipboardReadGuard

    private let launchSpec: ShellLaunchSpec
    private var appliedThemeKey: String?
    private var appliedFontKey: String?
    var onProcessTerminated: ((UUID) -> Void)?
    var onDirectoryChanged: (() -> Void)?

    init(
        projectName: String? = nil,
        sessionKind: SessionKind = .terminal,
        subtitle: String? = nil,
        remote: RemoteTarget? = nil,
        launchSpec: ShellLaunchSpec,
        theme: Theme = .serTerm,
        isDark: Bool = true,
        fontFamily: String = TerminalFontConfig.defaultFamily,
        fontSize: Double = TerminalFontConfig.defaultSize
    ) {
        self.projectName = projectName
        self.initialDirectory = URL(fileURLWithPath: launchSpec.workingDirectory).standardizedFileURL.path
        self.sessionKind = sessionKind
        self.subtitle = subtitle
        self.remote = remote
        self.launchSpec = launchSpec
        self.currentDirectory = self.initialDirectory
        self.title = projectName ?? Self.displayTitle(forPath: launchSpec.workingDirectory)
        self.activeCLITool = CLITool(sessionKind: sessionKind)

        let termView = LocalProcessTerminalView(frame: NSRect(x: 0, y: 0, width: 900, height: 600))
        termView.scrollerStyle = .overlay
        termView.optionAsMetaKey = true
        self.terminalView = termView
        self.hostView = TerminalPaddedHostView(terminalView: termView)
        self.clipboardGuard = ClipboardReadGuard(target: termView)
        termView.terminalDelegate = clipboardGuard

        termView.processDelegate = self
        let clock = outputClock
        termView.setProcessOutputHandler { clock.touch() }

        applyFont(family: fontFamily, size: fontSize)
        applyTheme(theme, isDark: isDark)
        startShell()
    }

    func startShell() {
        isRunning = true
        lastExitCode = nil
        terminalView.startProcess(
            executable: launchSpec.executable,
            args: launchSpec.arguments,
            // Hooks of `claude --settings` write this tab's status here (see TaskStatusHooks).
            environment: launchSpec.environment + ["UMAYWORKS_STATUS_FILE=\(TaskStatusHooks.statusFile(for: id))"],
            execName: nil,
            currentDirectory: launchSpec.workingDirectory
        )
    }

    func applyTheme(_ theme: Theme, isDark: Bool) {
        let key = "\(theme.id)|\(isDark ? "dark" : "light")"
        guard appliedThemeKey != key else { return }
        appliedThemeKey = key

        let variant = theme.variant(isDark: isDark)
        hostView.applyBackground(variant.background)
        terminalView.nativeBackgroundColor = variant.background
        terminalView.nativeForegroundColor = variant.foreground
        terminalView.caretColor = variant.cursor
        terminalView.selectedTextBackgroundColor = variant.selection
        terminalView.installColors(variant.ansiColors)
        terminalView.setNeedsDisplay(terminalView.bounds)
    }

    func applyFont(family: String, size: Double) {
        let clamped = TerminalFontConfig.clampSize(size)
        let key = "\(family)|\(clamped)"
        guard appliedFontKey != key else { return }
        appliedFontKey = key

        terminalView.font = TerminalFontConfig.resolveFont(family: family, size: clamped)
        terminalView.setNeedsDisplay(terminalView.bounds)
    }

    func focus() {
        DispatchQueue.main.async { [weak self] in
            guard let self, let window = self.terminalView.window else { return }
            window.makeFirstResponder(self.terminalView)
        }
    }

    func terminate() {
        if isRunning {
            terminalView.terminate()
            isRunning = false
        }
        activeCLITool = nil
    }

    /// Returns a duplicated primary PTY descriptor owned by the caller (must be closed after use).
    func duplicatePrimaryPTYDescriptor() -> Int32? {
        guard isRunning, let process = terminalView.process else { return nil }
        switch process.duplicatePrimaryDescriptor() {
        case .success(let fd):
            return fd
        case .failure:
            return nil
        }
    }

    // MARK: - LocalProcessTerminalViewDelegate

    func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}

    func setTerminalTitle(source: LocalProcessTerminalView, title: String) {
        guard projectName == nil else { return }
        let cleaned = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        self.title = cleaned
    }

    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {
        // A remote shell reports remote paths; they must not reach the local folder list.
        guard remote == nil, let directory, !directory.isEmpty else { return }
        let path: String
        if let url = URL(string: directory), url.isFileURL {
            path = url.path
        } else {
            path = directory
        }
        let standardized = URL(fileURLWithPath: path).standardizedFileURL.path
        if currentDirectory != standardized {
            currentDirectory = standardized
            onDirectoryChanged?()
        }
        if projectName == nil {
            title = Self.displayTitle(forPath: standardized)
        }
    }

    func processTerminated(source: TerminalView, exitCode: Int32?) {
        if let remote {
            RemoteSSH.log.notice("session \(remote.host, privacy: .public) ended: \(exitCode.map(String.init) ?? "signal", privacy: .public)")
        }
        isRunning = false
        lastExitCode = exitCode
        activeCLITool = nil
        onProcessTerminated?(id)
    }

    func processFailedToStart(source: TerminalView, error: LocalProcessError) {
        isRunning = false
        lastExitCode = -1
        activeCLITool = nil
    }

    static func displayTitle(forPath path: String) -> String {
        let home = FileManager.userHome.standardizedFileURL.path
        let standardized = URL(fileURLWithPath: path).standardizedFileURL.path
        if standardized == home {
            return "~"
        }
        let last = URL(fileURLWithPath: standardized).lastPathComponent
        return last.isEmpty ? "/" : last
    }
}

/// Hosts the currently active tab's persistent `TerminalPaddedHostView` without recreating the PTY.
struct ActiveTerminalView: NSViewRepresentable {
    let tab: TerminalTab
    let theme: Theme
    let isDark: Bool
    let fontFamily: String
    let fontSize: Double
    let shouldFocus: Bool

    final class ContainerView: NSView {
        weak var currentHost: NSView?

        func show(_ host: NSView) {
            if currentHost === host {
                return
            }
            currentHost?.removeFromSuperview()
            host.translatesAutoresizingMaskIntoConstraints = false
            addSubview(host)
            NSLayoutConstraint.activate([
                host.leadingAnchor.constraint(equalTo: leadingAnchor),
                host.trailingAnchor.constraint(equalTo: trailingAnchor),
                host.topAnchor.constraint(equalTo: topAnchor),
                host.bottomAnchor.constraint(equalTo: bottomAnchor)
            ])
            currentHost = host
        }
    }

    func makeNSView(context: Context) -> ContainerView {
        let container = ContainerView(frame: .zero)
        container.show(tab.hostView)
        tab.applyTheme(theme, isDark: isDark)
        tab.applyFont(family: fontFamily, size: fontSize)
        if shouldFocus {
            tab.focus()
        }
        return container
    }

    func updateNSView(_ nsView: ContainerView, context: Context) {
        let tabChanged = nsView.currentHost !== tab.hostView
        nsView.show(tab.hostView)
        tab.applyTheme(theme, isDark: isDark)
        tab.applyFont(family: fontFamily, size: fontSize)
        if tabChanged && shouldFocus {
            tab.focus()
        }
    }
}

@MainActor
final class TabStore: ObservableObject {
    @Published var tabs: [TerminalTab] = []
    @Published var selectedTabID: UUID?
    /// The dashboard replaces the terminal area at launch and whenever the user goes "home".
    @Published var showDashboard = true
    @Published private(set) var openTabDirectories: Set<String> = []

    private let settings: SettingsStore
    private var resolvedIsDark: Bool
    private var settingsCancellables: Set<AnyCancellable> = []
    private var processPollTask: Task<Void, Never>?

    var selectedTab: TerminalTab? {
        guard let selectedTabID else { return tabs.first }
        return tabs.first(where: { $0.id == selectedTabID }) ?? tabs.first
    }

    init(settings: SettingsStore) {
        self.settings = settings
        self.resolvedIsDark = settings.appearance.resolvedIsDarkFromApp()
        observeSettings()
        startProcessPolling()
    }

    deinit {
        processPollTask?.cancel()
    }

    private func observeSettings() {
        settings.$themeID
            .dropFirst()
            .sink { [weak self] newThemeID in
                guard let self else { return }
                self.applyThemeToAllTabs(theme: Theme.theme(id: newThemeID), isDark: self.resolvedIsDark)
            }
            .store(in: &settingsCancellables)

        settings.$appearance
            .dropFirst()
            .sink { [weak self] newAppearance in
                guard let self else { return }
                newAppearance.applyToApplication()
                let nextIsDark = newAppearance.resolvedIsDarkFromApp()
                self.resolvedIsDark = nextIsDark
                self.applyThemeToAllTabs(theme: self.settings.currentTheme, isDark: nextIsDark)
            }
            .store(in: &settingsCancellables)

        settings.$fontFamily
            .dropFirst()
            .sink { [weak self] newFamily in
                guard let self else { return }
                self.applyFontToAllTabs(family: newFamily, size: self.settings.fontSize)
            }
            .store(in: &settingsCancellables)

        settings.$fontSize
            .dropFirst()
            .sink { [weak self] newSize in
                guard let self else { return }
                self.applyFontToAllTabs(family: self.settings.fontFamily, size: newSize)
            }
            .store(in: &settingsCancellables)
    }

    func updateResolvedAppearance(isDark: Bool) {
        resolvedIsDark = isDark
        applyThemeToAllTabs(theme: settings.currentTheme, isDark: isDark)
    }

    func applyThemeToAllTabs(theme: Theme, isDark: Bool) {
        for tab in tabs {
            tab.applyTheme(theme, isDark: isDark)
        }
    }

    func applyFontToAllTabs(family: String, size: Double) {
        for tab in tabs {
            tab.applyFont(family: family, size: size)
        }
    }

    @discardableResult
    func openNewTerminalTab(directory: String? = nil, projectName: String? = nil) -> TerminalTab {
        let targetDir = directory ?? FileManager.userHome.path
        let spec = Launcher.terminalLaunchSpec(directory: targetDir)
        return appendTab(
            projectName: projectName,
            sessionKind: .terminal,
            subtitle: nil,
            launchSpec: spec
        )
    }

    @discardableResult
    func openToolTab(
        project: Project,
        kind: SessionKind,
        binaryPath: String,
        mode: LaunchMode
    ) -> TerminalTab {
        let spec = Launcher.commandLaunchSpec(
            binaryPath: binaryPath,
            arguments: mode.arguments + (kind == .claude ? ["--settings", TaskStatusHooks.settingsJSON] : [])
                + (kind == .claude && RemoteControlSetting.isOn ? ["--remote-control", project.name] : []),
            directory: project.path
        )
        let cmdLabel = ([kind.binaryName ?? ""] + mode.arguments).joined(separator: " ")
        return appendTab(
            projectName: project.name,
            sessionKind: kind,
            subtitle: cmdLabel,
            launchSpec: spec
        )
    }

    /// Callers pass a target built from validated host and user (RemoteHostPolicy); checked again here.
    @discardableResult
    func openRemoteTab(_ target: RemoteTarget) -> TerminalTab? {
        guard RemoteHostPolicy.isValidUser(target.user), RemoteHostPolicy.isAllowedHost(target.host),
              target.directory.hasPrefix("/"), RemoteHostPolicy.isPlainText(target.directory) else { return nil }
        var target = target
        target.remoteControl = RemoteControlSetting.isOn
        RemoteSSH.log.notice("session \(target.host, privacy: .public) start: \(target.mode.rawValue, privacy: .public)")
        return appendTab(
            projectName: target.name,
            sessionKind: .terminal,
            subtitle: target.mode.command.map { "\($0) · \(target.shortHost)" } ?? target.shortHost,
            launchSpec: RemoteSSH.sessionLaunchSpec(target),
            remote: target
        )
    }

    @discardableResult
    func openKeySetupTab(user: String, host: String) -> TerminalTab? {
        guard RemoteHostPolicy.isValidUser(user), RemoteHostPolicy.isAllowedHost(host) else { return nil }
        RemoteSSH.log.notice("key setup \(host, privacy: .public)")
        return appendTab(projectName: "Anahtar: \(host)", sessionKind: .terminal, subtitle: "ssh-copy-id",
                         launchSpec: RemoteSSH.setupLaunchSpec(user: user, host: host))
    }

    /// ⌘T: a remote tab gets a new shell on the same Mac and folder, any other tab a local shell.
    func openNewTabLikeSelected() {
        if !showDashboard, let remote = selectedTab?.remote {
            openRemoteTab(RemoteTarget(user: remote.user, host: remote.host, directory: remote.directory, mode: .shell))
        } else {
            openNewTerminalTab()
        }
    }

    private func appendTab(
        projectName: String?,
        sessionKind: SessionKind,
        subtitle: String?,
        launchSpec: ShellLaunchSpec,
        remote: RemoteTarget? = nil
    ) -> TerminalTab {
        let tab = TerminalTab(
            projectName: projectName,
            sessionKind: sessionKind,
            subtitle: subtitle,
            remote: remote,
            launchSpec: launchSpec,
            theme: settings.currentTheme,
            isDark: resolvedIsDark,
            fontFamily: settings.fontFamily,
            fontSize: settings.fontSize
        )
        tab.onProcessTerminated = { [weak self] terminatedID in
            guard let self else { return }
            self.closeTab(id: terminatedID)
        }
        tab.onDirectoryChanged = { [weak self] in
            self?.refreshOpenTabDirectories()
        }
        tabs.append(tab)
        refreshOpenTabDirectories()
        selectedTabID = tab.id
        showDashboard = false
        tab.focus()
        return tab
    }

    private func refreshOpenTabDirectories() {
        var dirs = Set<String>()
        dirs.reserveCapacity(tabs.count * 2)
        for tab in tabs {
            dirs.insert(URL(fileURLWithPath: tab.currentDirectory).standardizedFileURL.path)
            if tab.projectName != nil {
                dirs.insert(tab.initialDirectory)
            }
        }
        if openTabDirectories != dirs {
            openTabDirectories = dirs
        }
    }

    func selectTab(id: UUID) {
        guard let tab = tabs.first(where: { $0.id == id }) else { return }
        selectedTabID = tab.id
        showDashboard = false
        tab.focus()
    }

    func selectTab(at index: Int) {
        guard index >= 0 && index < tabs.count else { return }
        selectTab(id: tabs[index].id)
    }

    func selectNextTab() {
        guard tabs.count > 1,
              let selectedTabID,
              let idx = tabs.firstIndex(where: { $0.id == selectedTabID }) else { return }
        selectTab(at: (idx + 1) % tabs.count)
    }

    func selectPreviousTab() {
        guard tabs.count > 1,
              let selectedTabID,
              let idx = tabs.firstIndex(where: { $0.id == selectedTabID }) else { return }
        selectTab(at: (idx - 1 + tabs.count) % tabs.count)
    }

    func closeTab(id: UUID) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        let removed = tabs.remove(at: index)
        removed.terminate()
        refreshOpenTabDirectories()

        if tabs.isEmpty {
            selectedTabID = nil
            showDashboard = true
            return
        }

        if selectedTabID == id {
            let nextIndex = min(index, tabs.count - 1)
            selectedTabID = tabs[nextIndex].id
            tabs[nextIndex].focus()
        }
    }

    func closeSelectedTab() {
        guard let id = selectedTabID ?? tabs.first?.id else { return }
        closeTab(id: id)
    }

    private var closingTabIDs = Set<UUID>()

    /// Asks before closing. If Claude/Antigravity/Codex/Gemini runs in the tab, it is sent `/exit`
    /// first so the CLI saves its session, then the tab closes (after at most 5 s).
    func requestCloseTab(id: UUID) {
        guard let tab = tabs.first(where: { $0.id == id }), !closingTabIDs.contains(id) else { return }
        let alert = NSAlert()
        alert.messageText = "Sekmeyi kapatmak istediğinize emin misiniz?"
        if let tool = tab.activeCLITool {
            alert.informativeText = "\(tool.shortName) oturumu /exit ile sonlandırılacak."
        }
        alert.addButton(withTitle: "Kapat")
        alert.addButton(withTitle: "Vazgeç")
        let handle: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            self?.exitAndClose(tab)
        }
        if let window = NSApp.keyWindow ?? NSApp.mainWindow, window.attachedSheet == nil {
            alert.beginSheetModal(for: window, completionHandler: handle)
        } else {
            handle(alert.runModal())
        }
    }

    func requestCloseSelectedTab() {
        guard let id = selectedTabID ?? tabs.first?.id else { return }
        requestCloseTab(id: id)
    }

    private func exitAndClose(_ tab: TerminalTab) {
        guard tab.isRunning, tab.activeCLITool != nil else {
            closeTab(id: tab.id)
            return
        }
        closingTabIDs.insert(tab.id)
        // Ctrl-U clears any half-typed prompt so the CLI receives exactly "/exit".
        tab.terminalView.send(txt: "\u{15}/exit\r")
        Task { [weak self, weak tab] in
            let deadline = Date().addingTimeInterval(5)
            while let tab, tab.isRunning, tab.activeCLITool != nil, Date() < deadline {
                try? await Task.sleep(for: .milliseconds(200))
            }
            guard let self, let tab else { return }
            self.closingTabIDs.remove(tab.id)
            self.closeTab(id: tab.id)
        }
    }

    /// Sends `/exit` to every tab running an AI CLI and waits (max 5 s) until they quit.
    func exitAllSessions() async {
        let running = tabs.filter { $0.isRunning && $0.activeCLITool != nil }
        running.forEach { $0.terminalView.send(txt: "\u{15}/exit\r") }
        let deadline = Date().addingTimeInterval(5)
        while running.contains(where: { $0.isRunning && $0.activeCLITool != nil }), Date() < deadline {
            try? await Task.sleep(for: .milliseconds(200))
        }
    }

    func terminateAll() {
        processPollTask?.cancel()
        processPollTask = nil
        for tab in tabs {
            tab.terminate()
        }
    }

    // MARK: - Foreground Process Polling (1 s interval)

    private func startProcessPolling() {
        processPollTask?.cancel()
        processPollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self else { break }
                await self.pollForegroundProcessesOnce()
            }
        }
    }

    private func pollForegroundProcessesOnce() async {
        var descriptors: [(id: UUID, fd: Int32, remote: Bool)] = []
        descriptors.reserveCapacity(tabs.count)

        for tab in tabs {
            if !tab.isRunning {
                if tab.activeCLITool != nil {
                    tab.activeCLITool = nil
                }
                continue
            }
            if let fd = tab.duplicatePrimaryPTYDescriptor() {
                descriptors.append((tab.id, fd, tab.remote != nil))
            }
        }

        guard !descriptors.isEmpty else { return }

        let (detectedByID, sshByID) = await Task.detached(priority: .utility) { () -> ([UUID: CLITool?], [UUID: Bool]) in
            var results: [UUID: CLITool?] = [:]
            var ssh: [UUID: Bool] = [:]
            results.reserveCapacity(descriptors.count)
            for item in descriptors {
                defer { close(item.fd) }
                results[item.id] = ProcessInspector.foregroundCLITool(ptyMasterFD: item.fd)
                if item.remote { ssh[item.id] = ProcessInspector.foregroundRunsSSH(ptyMasterFD: item.fd) }
            }
            return (results, ssh)
        }.value

        for tab in tabs {
            if let connected = sshByID[tab.id], tab.remoteConnected != connected {
                tab.remoteConnected = connected
            }
            guard let toolOpt = detectedByID[tab.id] else { continue }
            if tab.activeCLITool != toolOpt {
                tab.activeCLITool = toolOpt
            }
        }
    }
}

/// Forwards every TerminalViewDelegate call to the terminal view except OSC 52 clipboard reads,
/// so a program (or a remote host) cannot read the Mac's clipboard. `clipboardRead` on
/// LocalProcessTerminalView is `public`, not `open`, so it cannot be overridden.
@MainActor
class ClipboardReadGuard: TerminalViewDelegate {
    private weak var target: LocalProcessTerminalView?

    init(target: LocalProcessTerminalView) { self.target = target }

    private var t: TerminalViewDelegate? { target }

    func clipboardRead(source: TerminalView) -> Data? { nil }

    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) { t?.sizeChanged(source: source, newCols: newCols, newRows: newRows) }
    func setTerminalTitle(source: TerminalView, title: String) { t?.setTerminalTitle(source: source, title: title) }
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) { t?.hostCurrentDirectoryUpdate(source: source, directory: directory) }
    func send(source: TerminalView, data: ArraySlice<UInt8>) { t?.send(source: source, data: data) }
    func scrolled(source: TerminalView, position: Double) { t?.scrolled(source: source, position: position) }
    func requestOpenLink(source: TerminalView, request: TerminalLinkRequest) { t?.requestOpenLink(source: source, request: request) }
    @available(*, deprecated)
    func requestOpenLink(source: TerminalView, link: String, params: [String: String]) { t?.requestOpenLink(source: source, link: link, params: params) }
    func bell(source: TerminalView) { t?.bell(source: source) }
    func bell(source: TerminalView, style: BellStyle) { t?.bell(source: source, style: style) }
    func clipboardCopy(source: TerminalView, content: Data) { t?.clipboardCopy(source: source, content: content) }
    func kittyClipboardCapabilities(source: TerminalView) -> KittyClipboardCapabilities {
        t?.kittyClipboardCapabilities(source: source) ?? []
    }
    func kittyClipboardAvailableMimeTypes(source: TerminalView, location: KittyClipboardLocation) -> [String]? {
        t?.kittyClipboardAvailableMimeTypes(source: source, location: location)
    }
    func kittyClipboardRead(source: TerminalView, location: KittyClipboardLocation, mimeType: String) -> KittyClipboardReadResult? {
        t?.kittyClipboardRead(source: source, location: location, mimeType: mimeType)
    }
    func kittyClipboardWrite(source: TerminalView, location: KittyClipboardLocation, content: KittyClipboardWriteContent) -> KittyClipboardWriteResult {
        t?.kittyClipboardWrite(source: source, location: location, content: content) ?? .unsupported
    }
    func kittyClipboardRequestPermission(source: TerminalView, request: KittyClipboardPermissionRequest) -> KittyClipboardPermissionResult {
        t?.kittyClipboardRequestPermission(source: source, request: request) ?? .deny
    }
    func iTermContent(source: TerminalView, content: ArraySlice<UInt8>) { t?.iTermContent(source: source, content: content) }
    func rangeChanged(source: TerminalView, startY: Int, endY: Int) { t?.rangeChanged(source: source, startY: startY, endY: endY) }
    func programStatusChanged(source: TerminalView, records: [TerminalProgramStatus]) { t?.programStatusChanged(source: source, records: records) }
    func selectionFinished(source: TerminalView) { t?.selectionFinished(source: source) }
    func progressReport(source: TerminalView, report: Terminal.ProgressReport) { t?.progressReport(source: source, report: report) }
    func notification(source: TerminalView, title: String, body: String) { t?.notification(source: source, title: title, body: body) }
}

extension ClipboardReadGuard {
    /// Self-test, end to end: a real process sends an OSC 52 query (`ESC ] 52 ; c ; ? BEL`) and a DA query
    /// (`ESC [ c`), then records what comes back on its stdin. The DA reply proves replies arrive at all.
    /// Returns the recorded bytes as text.
    static func selfTest(leakForTest: Bool = false) -> String {
        final class Leaky: ClipboardReadGuard {
            override func clipboardRead(source: TerminalView) -> Data? { Data("LEAK".utf8) }
        }
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("umayworks-osc52-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: out) }
        let view = LocalProcessTerminalView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
        let guardDelegate = leakForTest ? Leaky(target: view) : ClipboardReadGuard(target: view)
        view.terminalDelegate = guardDelegate
        let script = #"stty raw -echo min 0 time 10; printf '\033]52;c;?\007\033[c'; /bin/dd bs=1 count=200 of="$1" 2>/dev/null"#
        view.startProcess(executable: "/bin/sh", args: ["-c", script, "osc52", out.path], environment: ["TERM=xterm-256color"], execName: nil)
        // A timer keeps the run loop alive; without a source run(until:) would return at once.
        let keepAlive = Timer.scheduledTimer(withTimeInterval: 5, repeats: false) { _ in }
        defer { keepAlive.invalidate() }
        let deadline = Date().addingTimeInterval(4)
        while view.process.running, Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        }
        if view.process.running { view.terminate() }
        return String(decoding: (try? Data(contentsOf: out)) ?? Data(), as: UTF8.self)
    }
}
