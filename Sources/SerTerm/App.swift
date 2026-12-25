import AppKit
import SwiftUI

/// Refers directly to `SwiftUI.State<Value>` property wrapper so builds work with
/// Command Line Tools alone (without the Xcode-bundled `SwiftUIMacros` plugin).
typealias ViewState<Value> = SwiftUI.State<Value>

@main
enum SerTermEntry {
    static func main() {
        if CommandLine.arguments.contains("--self-test") {
            SelfTest.runAllAndExit()
        } else if let i = CommandLine.arguments.firstIndex(of: "--render-dashboard"), i + 1 < CommandLine.arguments.count {
            // Draws the dashboard with real projects into a PNG (UI check without screen access).
            MainActor.assumeIsolated {
                let vm = ProjectsViewModel(autoRefresh: false)
                vm.groups = ProjectScanner.scan(root: vm.rootURL)
                let paths = vm.groups.flatMap(\.projects).map(\.path)
                var git: [String: GitInfo] = [:]
                for p in paths { git[p] = GitStatusReader.read(path: p) }
                let dark = CommandLine.arguments.contains("--dark")
                let settingsShot = CommandLine.arguments.contains("--settings")
                let view = Group {
                    if settingsShot {
                        SettingsView(settings: SettingsStore())
                    } else if CommandLine.arguments.contains("--sidebar") {
                        ProjectsSidebar(viewModel: vm, usageViewModel: UsageViewModel(), isSearchFocused: .constant(false),
                                        onLaunchTerminal: { _ in }, onLaunchTool: { _, _, _, _ in }, onReturnFocusToTerminal: {},
                                        onOpenRemote: { _ in })
                            .frame(width: 320)
                    } else {
                        DashboardView(projects: vm, onOpenTerminal: { _ in }, onOpenTool: { _, _, _ in }, previewGit: git,
                                      onOpenRemote: CommandLine.arguments.contains("--remote") ? { _ in } : nil,
                                      onRemoteKeySetup: { _, _ in })
                    }
                }
                    .frame(width: settingsShot ? 520 : 1100, height: settingsShot ? 820 : 900)
                    .background(dark ? Color(white: 0.11) : Color.white)
                    .environment(\.colorScheme, dark ? .dark : .light)
                _ = NSApplication.shared
                let host = NSHostingView(rootView: view)
                host.frame = NSRect(x: 0, y: 0, width: settingsShot ? 520 : 1100, height: settingsShot ? 820 : 900)
                let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
                window.contentView = host
                host.layoutSubtreeIfNeeded()
                RunLoop.main.run(until: Date().addingTimeInterval(settingsShot ? 3 : 0.5))
                if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                    host.cacheDisplay(in: host.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: CommandLine.arguments[i + 1]))
                }
            }
            exit(0)
        } else if CommandLine.arguments.contains("--usage-probe") {
            // Prints quota windows from the direct sources (no CodexBar); never prints tokens.
            for (provider, entry) in DirectUsageService.fetchAll().sorted(by: { $0.key.rawValue < $1.key.rawValue }) {
                for w in entry.orderedWindows {
                    print("\(provider.rawValue)\t\(w.displayLabel)\tused \(w.usedPercent)%\treset \(w.resetDate.map { "\($0)" } ?? "-")")
                }
            }
            exit(0)
        } else {
            SerTermApp.main()
        }
    }
}

// MARK: - SwiftUI Application

struct SerTermApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var settings: SettingsStore
    @StateObject private var tabStore: TabStore
    @StateObject private var projectsViewModel = ProjectsViewModel()
    @StateObject private var usageViewModel: UsageViewModel
    @ViewState private var showSidebar: Bool = true
    @ViewState private var isSearchFocused: Bool = false

    init() {
        let settingsStore = SettingsStore()
        let store = TabStore(settings: settingsStore)
        _settings = StateObject(wrappedValue: settingsStore)
        _tabStore = StateObject(wrappedValue: store)
        AppDelegate.sharedSettings = settingsStore
        AppDelegate.sharedTabStore = store
        // One instance for the sidebar and the notch bridge, so quotas are polled once.
        let usage = UsageViewModel()
        _usageViewModel = StateObject(wrappedValue: usage)
        AppDelegate.sharedUsage = usage
    }

    var body: some Scene {
        WindowGroup {
            ContentView(
                settings: settings,
                tabStore: tabStore,
                projectsViewModel: projectsViewModel,
                usageViewModel: usageViewModel,
                showSidebar: $showSidebar,
                isSearchFocused: $isSearchFocused
            )
            .frame(minWidth: 760, minHeight: 480)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1180, height: 740)
        // umayworks:// links go to AppDelegate.application(_:open:); without this SwiftUI opens a new window per link.
        .handlesExternalEvents(matching: [])
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Yeni Sekme") {
                    tabStore.openNewTabLikeSelected()
                }
                .keyboardShortcut("t", modifiers: .command)

                Button("Sekmeyi Kapat") {
                    tabStore.requestCloseSelectedTab()
                }
                .keyboardShortcut("w", modifiers: .command)
            }

            CommandMenu("Görünüm") {
                Button(showSidebar ? "Projeler Panelini Gizle" : "Projeler Panelini Göster") {
                    withAnimation(.easeOut(duration: 0.16)) {
                        showSidebar.toggle()
                    }
                    if !showSidebar {
                        isSearchFocused = false
                        tabStore.selectedTab?.focus()
                    }
                }
                .keyboardShortcut("b", modifiers: .command)

                Button("Projelerde Ara") {
                    if !showSidebar {
                        withAnimation(.easeOut(duration: 0.16)) {
                            showSidebar = true
                        }
                    }
                    isSearchFocused = true
                }
                .keyboardShortcut("f", modifiers: [.command, .shift])

                Button("Projeleri ve Kullanımı Yenile") {
                    projectsViewModel.refresh(invalidatePathCache: true)
                    usageViewModel.refresh(invalidatePathCache: false)
                }
                .keyboardShortcut("r", modifiers: [.command, .shift])

                Divider()

                Button("Yazı Boyutunu Büyüt") {
                    settings.increaseFontSize()
                }
                .keyboardShortcut("+", modifiers: .command)

                Button("Yazı Boyutunu Küçült") {
                    settings.decreaseFontSize()
                }
                .keyboardShortcut("-", modifiers: .command)

                Button("Yazı Boyutunu Sıfırla") {
                    settings.resetFontSize()
                }
                .keyboardShortcut("0", modifiers: .command)
            }

            CommandMenu("Sekmeler") {
                Button("Önceki Sekme") {
                    tabStore.selectPreviousTab()
                }
                .keyboardShortcut("[", modifiers: [.command, .shift])

                Button("Sonraki Sekme") {
                    tabStore.selectNextTab()
                }
                .keyboardShortcut("]", modifiers: [.command, .shift])

                Divider()

                ForEach(1...9, id: \.self) { number in
                    Button("Sekme \(number)") {
                        tabStore.selectTab(at: number - 1)
                    }
                    .keyboardShortcut(KeyEquivalent(Character("\(number)")), modifiers: .command)
                }
            }
        }

        Settings {
            SettingsView(settings: settings)
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static weak var sharedTabStore: TabStore?
    static weak var sharedSettings: SettingsStore?
    static weak var sharedUsage: UsageViewModel?
    private var keyMonitor: Any?
    private var notchBridge: NotchBridge?

    /// Brings the main window forward with that tab selected; an unknown id only activates the app.
    static func focusTab(_ id: UUID) {
        guard let store = sharedTabStore else { return }
        store.selectTab(id: id)
        NSApp.activate(ignoringOtherApps: true)
        if let window = NSApp.windows.first(where: { !($0 is NSPanel) && $0.styleMask.contains(.fullSizeContentView) }) {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
        }
        store.selectedTab?.focus()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        Self.sharedSettings?.applyAppearance()
        NSApp.activate(ignoringOtherApps: true)
        Updater.checkAtLaunch()
        if let usage = Self.sharedUsage {
            // The notch itself is drawn by umbar; UmayWorks only publishes the status file.
            notchBridge = NotchBridge(model: NotchModel(tabStore: Self.sharedTabStore), usage: usage)
        }

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let charsIgnoring = event.charactersIgnoringModifiers?.lowercased()
            let chars = event.characters

            // Cmd+W: close selected tab in the main terminal window (never hijack Settings window).
            if flags == .command, charsIgnoring == "w" {
                if let window = NSApp.keyWindow,
                   window.sheets.isEmpty,
                   window.styleMask.contains(.fullSizeContentView) {
                    MainActor.assumeIsolated {
                        if let store = AppDelegate.sharedTabStore, !store.tabs.isEmpty {
                            store.requestCloseSelectedTab()
                        } else {
                            window.performClose(nil)
                        }
                    }
                    return nil
                }
                return event
            }

            // Font size shortcuts: Cmd+ / Cmd=, Cmd-, Cmd0 (works on US & Turkish layouts).
            if (flags == .command && (charsIgnoring == "=" || charsIgnoring == "+" || chars == "=" || chars == "+"))
                || (flags == [.command, .shift] && (chars == "+" || chars == "=" || charsIgnoring == "+")) {
                MainActor.assumeIsolated {
                    AppDelegate.sharedSettings?.increaseFontSize()
                }
                return nil
            }

            if (flags == .command && (charsIgnoring == "-" || chars == "-"))
                || (flags == [.command, .shift] && chars == "-") {
                MainActor.assumeIsolated {
                    AppDelegate.sharedSettings?.decreaseFontSize()
                }
                return nil
            }

            if flags == .command && (charsIgnoring == "0" || chars == "0") {
                MainActor.assumeIsolated {
                    AppDelegate.sharedSettings?.resetFontSize()
                }
                return nil
            }

            return event
        }
    }

    /// `umayworks://tab/<UUID>` from umbar selects that tab; anything else only brings UmayWorks forward.
    func application(_ application: NSApplication, open urls: [URL]) {
        if let id = urls.lazy.compactMap(NotchBridge.tabID(from:)).first {
            Self.focusTab(id)
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // While updating, windows are hidden on purpose; quitting then would kill the download.
        !Updater.isUpdating
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        AppDelegate.sharedTabStore?.terminateAll()
        notchBridge?.remove()
    }
}

// MARK: - Main Window View

struct ContentView: View {
    @ObservedObject var settings: SettingsStore
    @ObservedObject var tabStore: TabStore
    @ObservedObject var projectsViewModel: ProjectsViewModel
    @ObservedObject var usageViewModel: UsageViewModel
    @Binding var showSidebar: Bool
    @Binding var isSearchFocused: Bool

    @Environment(\.colorScheme) private var colorScheme
    @ViewState private var isFullScreen: Bool = false
    @ObservedObject private var updateStatus = UpdateStatus.shared

    private var isDark: Bool {
        settings.appearance.resolvedIsDark(systemColorScheme: colorScheme)
    }

    private var currentTheme: Theme {
        settings.currentTheme
    }

    private var currentVariant: ThemeVariant {
        currentTheme.variant(isDark: isDark)
    }

    private var terminalBgColor: Color {
        currentVariant.backgroundColor
    }

    private var chromeBgColor: Color {
        currentVariant.chromeColor
    }

    var body: some View {
        VStack(spacing: 0) {
            tabBar

            Divider()
                .opacity(isDark ? 0.35 : 0.65)

            HStack(spacing: 0) {
                terminalPane
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                if showSidebar {
                    ProjectsSidebar(
                        viewModel: projectsViewModel,
                        usageViewModel: usageViewModel,
                        isSearchFocused: $isSearchFocused,
                        openTabDirectories: tabStore.openTabDirectories,
                        accentColor: currentVariant.accentColor,
                        onLaunchTerminal: openTerminal,
                        onLaunchTool: openTool,
                        onReturnFocusToTerminal: {
                            isSearchFocused = false
                            tabStore.selectedTab?.focus()
                        },
                        onOpenRemote: { tabStore.openRemoteTab($0) },
                        openRemoteKeys: Set(tabStore.tabs.compactMap { $0.remote.map { "\($0.host)|\($0.directory)" } }),
                        selectedRemoteKey: tabStore.showDashboard ? nil : tabStore.selectedTab?.remote.map { "\($0.host)|\($0.directory)" }
                    )
                    .frame(width: projectsViewModel.sidebarWidth)
                    .overlay(alignment: .leading) {
                        SidebarResizeHandle(
                            sidebarWidth: $projectsViewModel.sidebarWidth,
                            isDark: isDark,
                            accentColor: currentVariant.accentColor,
                            onReset: {
                                projectsViewModel.resetSidebarWidth()
                            }
                        )
                        .offset(x: -3.5)
                    }
                    .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
        }
        .tint(currentVariant.accentColor)
        .background(terminalBgColor)
        .background(
            WindowAccessor(
                backgroundColor: currentVariant.background,
                onFullScreenChanged: { fullScreen in
                    isFullScreen = fullScreen
                }
            )
        )
        .ignoresSafeArea(.container, edges: .top)
        .onAppear {
            settings.applyAppearance()
            tabStore.updateResolvedAppearance(isDark: isDark)
        }
        .onChange(of: isDark) { _, newIsDark in
            tabStore.updateResolvedAppearance(isDark: newIsDark)
        }
    }

    private func openTerminal(_ project: Project) {
        isSearchFocused = false
        projectsViewModel.markOpened(project)
        tabStore.openNewTerminalTab(directory: project.path, projectName: project.name)
    }

    private func openTool(_ project: Project, _ kind: SessionKind, _ binaryPath: String, _ mode: LaunchMode) {
        isSearchFocused = false
        projectsViewModel.markOpened(project)
        tabStore.openToolTab(project: project, kind: kind, binaryPath: binaryPath, mode: mode)
    }

    private var tabBar: some View {
        HStack(spacing: 8) {
            if !isFullScreen {
                Color.clear
                    .frame(width: 72, height: 1)
            }

            Button {
                isSearchFocused = false
                tabStore.showDashboard = true
            } label: {
                Image(systemName: "square.grid.2x2")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(tabStore.showDashboard ? Color.primary : Color.secondary)
                    .frame(width: 26, height: 26)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(tabStore.showDashboard ? Color.primary.opacity(isDark ? 0.11 : 0.08) : Color.clear)
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(SubtleIconButtonStyle())
            .help("Dashboard")
            .accessibilityLabel("Dashboard")

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(Array(tabStore.tabs.enumerated()), id: \.element.id) { index, tab in
                        TabPillView(
                            tab: tab,
                            index: index,
                            isSelected: !tabStore.showDashboard && tabStore.selectedTab?.id == tab.id,
                            canClose: true,
                            isDark: isDark,
                            onSelect: {
                                isSearchFocused = false
                                tabStore.selectTab(id: tab.id)
                            },
                            onClose: {
                                tabStore.requestCloseTab(id: tab.id)
                            }
                        )
                    }
                }
                .padding(.vertical, 5)
            }

            HStack(spacing: 4) {
                Button {
                    isSearchFocused = false
                    tabStore.openNewTerminalTab()
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 26, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(SubtleIconButtonStyle())
                .help("Yeni sekme (⌘T)")
                .accessibilityLabel("Yeni sekme")

                if let version = updateStatus.available {
                    Button {
                        Updater.installAvailable()
                    } label: {
                        Label("Güncelle", systemImage: "arrow.down.circle.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .padding(.horizontal, 8)
                            .frame(height: 22)
                            .foregroundStyle(.white)
                            .background(Capsule().fill(Color.accentColor))
                    }
                    .buttonStyle(.plain)
                    .help("UmayWorks \(version) yayında. Açık Claude/Antigravity oturumları /exit ile kapanır, uygulama güncellenip yeniden başlar.")
                    .accessibilityLabel("Yeni güncelleme var, güncelle")
                }

                SettingsLink {
                    Image(systemName: "gearshape")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 26, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(SubtleIconButtonStyle())
                .help("Ayarlar")
                .accessibilityLabel("Ayarlar")

                Button {
                    withAnimation(.easeOut(duration: 0.16)) {
                        showSidebar.toggle()
                    }
                    if !showSidebar {
                        isSearchFocused = false
                        tabStore.selectedTab?.focus()
                    }
                } label: {
                    Image(systemName: "sidebar.right")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(showSidebar ? Color.primary : Color.secondary)
                        .frame(width: 26, height: 26)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(showSidebar ? Color.primary.opacity(isDark ? 0.11 : 0.08) : Color.clear)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(SubtleIconButtonStyle())
                .help("Projeler panelini göster/gizle (⌘B)")
                .accessibilityLabel(showSidebar ? "Projeler panelini gizle" : "Projeler panelini göster")
            }
            .padding(.trailing, 10)
        }
        .frame(height: 40)
        .background(
            ZStack {
                chromeBgColor
                WindowDragArea()
            }
        )
    }

    @ViewBuilder
    private var terminalPane: some View {
        if tabStore.showDashboard || tabStore.tabs.isEmpty {
            DashboardView(
                projects: projectsViewModel,
                onOpenTerminal: openTerminal,
                onOpenTool: { project, kind, mode in
                    projectsViewModel.launchToolDirectly(project: project, kind: kind, mode: mode, onLaunchTool: openTool)
                },
                onOpenRemote: { tabStore.openRemoteTab($0) },
                onRemoteKeySetup: { tabStore.openKeySetupTab(user: $0, host: $1) }
            )
        } else if let activeTab = tabStore.selectedTab {
            ZStack(alignment: .bottom) {
                ActiveTerminalView(
                    tab: activeTab,
                    theme: currentTheme,
                    isDark: isDark,
                    fontFamily: settings.fontFamily,
                    fontSize: settings.fontSize,
                    shouldFocus: !isSearchFocused
                )
                .background(terminalBgColor)

                if !activeTab.isRunning {
                    SessionEndedBar(
                        exitCode: activeTab.lastExitCode,
                        onRestart: {
                            activeTab.startShell()
                            activeTab.focus()
                        }
                    )
                    .padding(16)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
        } else {
            terminalBgColor
        }
    }
}

/// Active-tab highlight, stored as "#RRGGBB"; empty means the system accent color.
enum ActiveTabColor {
    static let key = "serterm.activeTabColor"

    static func color(from hex: String) -> Color {
        guard hex.count == 7, hex.hasPrefix("#"), let v = UInt32(hex.dropFirst(), radix: 16) else { return .accentColor }
        return Color(.sRGB, red: Double(v >> 16 & 0xFF) / 255, green: Double(v >> 8 & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }

    static func hex(from color: Color) -> String {
        guard let c = NSColor(color).usingColorSpace(.sRGB) else { return "" }
        func byte(_ x: CGFloat) -> Int { Int((min(max(x, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(c.redComponent), byte(c.greenComponent), byte(c.blueComponent))
    }
}

private struct TabPillView: View {
    @ObservedObject var tab: TerminalTab
    let index: Int
    let isSelected: Bool
    let canClose: Bool
    let isDark: Bool
    let onSelect: () -> Void
    let onClose: () -> Void

    @ViewState private var isHovered: Bool = false
    @AppStorage(ActiveTabColor.key) private var activeTabHex = ""

    var body: some View {
        HStack(spacing: 6) {
            sessionBadge

            Text(tab.title)
                .font(.system(size: 12, weight: isSelected ? .medium : .regular))
                .foregroundStyle(isSelected ? .primary : .secondary)
                .lineLimit(1)
                .truncationMode(.middle)

            if canClose && (isHovered || isSelected) {
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 16, height: 16)
                        .background(
                            Circle()
                                .fill(Color.primary.opacity(isHovered ? 0.10 : 0.0))
                        )
                }
                .buttonStyle(.plain)
                .help("Sekmeyi kapat (⌘W)")
                .accessibilityLabel("Sekmeyi kapat: \(tab.title)")
            } else if index < 9 {
                Text("⌘\(index + 1)")
                    .font(.system(size: 9.5, weight: .medium, design: .rounded))
                    .foregroundStyle(.quaternary)
                    .frame(minWidth: 16)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .frame(minWidth: 96, maxWidth: 210)
        .background(pillBackground)
        .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .onTapGesture(perform: onSelect)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.1)) {
                isHovered = hovering
            }
        }
        .help(tabTooltip)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityTitle)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    private var tabTooltip: String {
        if let remote = tab.remote {
            return "\(remote.user)@\(remote.host):\(remote.directory)\(tab.remoteConnected ? "" : " · bağlı değil")"
        }
        let base = tab.subtitle.map { "\(tab.title) — \($0)" } ?? tab.currentDirectory
        if let tool = tab.activeCLITool {
            return "\(tool.displayName) · \(base)"
        }
        return base
    }

    private var accessibilityTitle: String {
        if let remote = tab.remote {
            return "Sekme \(index + 1): uzak Mac \(remote.host), \(tab.title)"
        }
        if let tool = tab.activeCLITool {
            return "Sekme \(index + 1): \(tool.displayName), \(tab.title)"
        }
        return "Sekme \(index + 1): \(tab.title)"
    }

    @ViewBuilder
    private var sessionBadge: some View {
        if let remote = tab.remote {
            // Green while ssh runs in the foreground; grey while the tab waits to reconnect.
            HStack(spacing: 3) {
                Image(systemName: "network")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(tab.remoteConnected ? Color.green : Color.secondary)
                Text(remote.shortHost)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        } else if let tool = tab.activeCLITool {
            ToolLogoView(
                tool: tool,
                size: 14,
                tint: SessionBadgeStyle.color(for: tool),
                fallbackWeight: .semibold,
                fallbackScale: 0.8
            )
        } else {
            Image(systemName: "terminal")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(isSelected ? .secondary : .tertiary)
        }
    }

    @ViewBuilder
    private var pillBackground: some View {
        if isSelected {
            let tint = ActiveTabColor.color(from: activeTabHex)
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(tint.opacity(isDark ? 0.30 : 0.20))
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(tint.opacity(0.9), lineWidth: 1.5)
                )
                .shadow(
                    color: Color.black.opacity(isDark ? 0.25 : 0.06),
                    radius: 2,
                    y: 1
                )
        } else if isHovered {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color.primary.opacity(isDark ? 0.055 : 0.045))
        } else {
            Color.clear
        }
    }
}

private struct SessionEndedBar: View {
    let exitCode: Int32?
    let onRestart: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "info.circle")
                .foregroundStyle(.secondary)
            Text(exitCode.map { "Oturum sona erdi (kod \($0))" } ?? "Oturum sona erdi")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
            Button("Yeniden Başlat", action: onRestart)
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(.regularMaterial, in: Capsule())
        .overlay(
            Capsule()
                .strokeBorder(Color.primary.opacity(0.1), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
    }
}

private struct WindowAccessor: NSViewRepresentable {
    let backgroundColor: NSColor
    let onFullScreenChanged: (Bool) -> Void

    final class Coordinator: NSObject {
        var observers: [NSObjectProtocol] = []
        let onFullScreenChanged: (Bool) -> Void

        init(onFullScreenChanged: @escaping (Bool) -> Void) {
            self.onFullScreenChanged = onFullScreenChanged
        }

        deinit {
            for observer in observers {
                NotificationCenter.default.removeObserver(observer)
            }
        }

        func attach(to window: NSWindow) {
            guard observers.isEmpty else { return }
            let center = NotificationCenter.default
            observers.append(
                center.addObserver(forName: NSWindow.willEnterFullScreenNotification, object: window, queue: .main) { [weak self] _ in
                    self?.onFullScreenChanged(true)
                }
            )
            observers.append(
                center.addObserver(forName: NSWindow.willExitFullScreenNotification, object: window, queue: .main) { [weak self] _ in
                    self?.onFullScreenChanged(false)
                }
            )
            onFullScreenChanged(window.styleMask.contains(.fullScreen))
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onFullScreenChanged: onFullScreenChanged)
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        DispatchQueue.main.async {
            if let window = view.window {
                configure(window: window)
                context.coordinator.attach(to: window)
            }
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async {
            if let window = nsView.window {
                configure(window: window)
                context.coordinator.attach(to: window)
            }
        }
    }

    private func configure(window: NSWindow) {
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.styleMask.insert(.fullSizeContentView)
        window.isMovableByWindowBackground = false
        window.backgroundColor = backgroundColor
        window.toolbar = nil
    }
}

// MARK: - Settings Window (`⌘,`)

struct SettingsView: View {
    @ObservedObject var settings: SettingsStore
    @Environment(\.colorScheme) private var colorScheme
    @ViewState private var fontFamilies: [String] = TerminalFontConfig.installedMonospacedFamilies()
    @AppStorage(AIToolSettings.key) private var disabledTools = ""
    @AppStorage(ActiveTabColor.key) private var activeTabHex = ""
    @ViewState private var installedTools: [CLITool: Bool] = [:]
    @ObservedObject private var updateStatus = UpdateStatus.shared

    private var isDark: Bool {
        settings.appearance.resolvedIsDark(systemColorScheme: colorScheme)
    }

    private var activeVariant: ThemeVariant {
        settings.currentVariant(isDark: isDark)
    }

    private var availableFamilies: [String] {
        if fontFamilies.contains(settings.fontFamily) {
            return fontFamilies
        }
        return [settings.fontFamily] + fontFamilies
    }

    nonisolated private static func binaryName(_ tool: CLITool) -> String {
        tool == .antigravity ? "agy" : tool.rawValue
    }

    private func toolNote(_ tool: CLITool) -> String {
        var parts: [String] = []
        if let installed = installedTools[tool] { parts.append(installed ? "kurulu" : "bulunamadı") }
        if tool == .codex || tool == .gemini { parts.append("yalnızca kullanım") }
        return parts.joined(separator: " · ")
    }

    private var updateLine: String {
        if updateStatus.isChecking { return "Kontrol ediliyor…" }
        guard let result = updateStatus.lastResult else { return "Henüz kontrol edilmedi" }
        let when = updateStatus.lastChecked.map { " · son kontrol \($0.formatted(date: .omitted, time: .shortened))" } ?? ""
        switch result {
        case "Güncel": return "En son sürüm kullanılıyor" + when
        case "Kontrol edilemedi": return "GitHub'a ulaşılamadı" + when
        default: return "Yeni sürüm: \(result)" + when
        }
    }

    private let themeColumns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            // Sürüm ve güncelleme
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Sürüm \(Updater.currentVersion)")
                        .font(.system(size: 12.5, weight: .semibold))
                    Text(updateLine)
                        .font(.system(size: 11))
                        .foregroundStyle(updateStatus.available != nil ? Color.accentColor : .secondary)
                }
                Spacer(minLength: 0)
                if updateStatus.isChecking {
                    ProgressView().controlSize(.small)
                }
                if updateStatus.available != nil {
                    Button("Güncelle") { Updater.installAvailable() }
                        .buttonStyle(.borderedProminent)
                }
                Button("Güncellemeleri kontrol et") {
                    Updater.checkManually()
                }
                .disabled(updateStatus.isChecking)
            }

            // Yapay zeka araçları
            VStack(alignment: .leading, spacing: 8) {
                Text("Yapay zeka araçları")
                    .font(.system(size: 12.5, weight: .semibold))
                ForEach(AIToolSettings.all, id: \.self) { tool in
                    Toggle(isOn: Binding(
                        get: { AIToolSettings.isEnabled(tool, disabled: disabledTools) },
                        set: { disabledTools = AIToolSettings.setting(tool, enabled: $0, in: disabledTools) }
                    )) {
                        HStack(spacing: 8) {
                            ToolLogoView(tool: tool, size: 14)
                                .frame(width: 18)
                            Text(tool.displayName)
                            Text(toolNote(tool))
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                            Spacer(minLength: 0)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .toggleStyle(.switch)
                    .controlSize(.small)
                }
                Text("Kapalı araçlar kullanım panelinde, proje düğmelerinde ve menülerde gösterilmez.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .task {
                let found = await Task.detached {
                    Dictionary(uniqueKeysWithValues: AIToolSettings.all.map { tool in
                        (tool, Launcher.resolveBinary(Self.binaryName(tool)) != nil)
                    })
                }.value
                installedTools = found
            }

            Divider()
                .opacity(isDark ? 0.35 : 0.6)

            // Görünüm
            settingsRow(title: "Görünüm") {
                Picker("Görünüm", selection: $settings.appearance) {
                    ForEach(AppAppearance.allCases) { option in
                        Text(option.displayName).tag(option)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            settingsRow(title: "Sekme") {
                ColorPicker("Aktif sekme rengi", selection: Binding(
                    get: { ActiveTabColor.color(from: activeTabHex) },
                    set: { activeTabHex = ActiveTabColor.hex(from: $0) }
                ), supportsOpacity: false)
                .labelsHidden()
                if !activeTabHex.isEmpty {
                    Button("Varsayılan") { activeTabHex = "" }
                        .controlSize(.small)
                }
                Spacer()
            }

            // Tema
            VStack(alignment: .leading, spacing: 8) {
                Text("Tema")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.primary)

                LazyVGrid(columns: themeColumns, spacing: 10) {
                    ForEach(Theme.builtIn) { theme in
                        ThemePreviewCard(
                            theme: theme,
                            isDark: isDark,
                            isSelected: settings.themeID == theme.id
                        ) {
                            settings.themeID = theme.id
                        }
                    }
                }
            }

            Divider()
                .opacity(isDark ? 0.35 : 0.6)

            // Yazı tipi
            settingsRow(title: "Yazı tipi") {
                Picker("Yazı tipi", selection: $settings.fontFamily) {
                    ForEach(availableFamilies, id: \.self) { family in
                        Text(family)
                            .tag(family)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            // Boyut
            settingsRow(title: "Boyut") {
                HStack(spacing: 10) {
                    Slider(
                        value: $settings.fontSize,
                        in: TerminalFontConfig.minSize...TerminalFontConfig.maxSize,
                        step: 1
                    )

                    Text("\(Int(settings.fontSize.rounded())) pt")
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                        .frame(width: 44, alignment: .trailing)

                    Stepper(
                        "",
                        value: $settings.fontSize,
                        in: TerminalFontConfig.minSize...TerminalFontConfig.maxSize,
                        step: 1
                    )
                    .labelsHidden()

                    if settings.fontSize != TerminalFontConfig.defaultSize {
                        Button("Sıfırla") {
                            settings.resetFontSize()
                        }
                        .controlSize(.small)
                        .help("Varsayılan boyuta dön (⌘0)")
                    }
                }
            }

            // Live font & theme sample preview
            fontSamplePreview
        }
        .padding(20)
        .frame(width: 448)
        .tint(activeVariant.accentColor)
        .onAppear {
            fontFamilies = TerminalFontConfig.installedMonospacedFamilies()
        }
    }

    private func settingsRow<Content: View>(
        title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Text(title)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(.primary)
                .frame(width: 72, alignment: .leading)

            content()
        }
    }

    private var fontSamplePreview: some View {
        let resolvedFont = Font(settings.terminalFont)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text("~/Projeler/umayworks")
                    .foregroundStyle(activeVariant.accentColor)
                Text("$")
                    .foregroundStyle(activeVariant.foregroundColor.opacity(0.65))
                Text("swift build -c release")
                    .foregroundStyle(activeVariant.foregroundColor)
                Rectangle()
                    .fill(activeVariant.cursorColor)
                    .frame(width: 7, height: max(12, CGFloat(settings.fontSize)))
            }
            .font(resolvedFont)
            .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(activeVariant.backgroundColor)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.primary.opacity(isDark ? 0.14 : 0.10), lineWidth: 1)
        )
        .help("Yazı boyutu kısayolları: ⌘+ büyüt, ⌘− küçült, ⌘0 sıfırla")
    }
}

private struct ThemePreviewCard: View {
    let theme: Theme
    let isDark: Bool
    let isSelected: Bool
    let onSelect: () -> Void

    @ViewState private var isHovered: Bool = false

    private var variant: ThemeVariant {
        theme.variant(isDark: isDark)
    }

    var body: some View {
        Button(action: onSelect) {
            VStack(alignment: .leading, spacing: 7) {
                // Mini terminal swatch preview
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 4) {
                        Text("$")
                            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(variant.accentColor)
                        Text("echo umayworks")
                            .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(variant.foregroundColor)
                            .lineLimit(1)
                        Rectangle()
                            .fill(variant.cursorColor)
                            .frame(width: 4.5, height: 10)
                        Spacer(minLength: 0)
                    }

                    HStack(spacing: 4) {
                        ForEach(Array(variant.previewAnsiSwatches.enumerated()), id: \.offset) { _, swatch in
                            Circle()
                                .fill(swatch)
                                .frame(width: 9, height: 9)
                        }
                        Spacer(minLength: 0)
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(variant.backgroundColor)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(Color.primary.opacity(isDark ? 0.12 : 0.10), lineWidth: 0.75)
                )

                HStack(spacing: 6) {
                    Text(theme.name)
                        .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(.primary)

                    Spacer()

                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(variant.accentColor)
                    }
                }
                .padding(.horizontal, 2)
            }
            .padding(8)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(
                        isSelected
                            ? variant.accentColor.opacity(isDark ? 0.14 : 0.10)
                            : Color.primary.opacity(isHovered ? (isDark ? 0.06 : 0.04) : (isDark ? 0.03 : 0.02))
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(
                        isSelected
                            ? variant.accentColor.opacity(0.75)
                            : Color.primary.opacity(isDark ? 0.12 : 0.09),
                        lineWidth: isSelected ? 1.5 : 1
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.1)) {
                isHovered = hovering
            }
        }
        .accessibilityLabel("\(theme.name) teması")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct WindowDragArea: NSViewRepresentable {
    final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
        override func mouseDown(with event: NSEvent) {
            window?.performDrag(with: event)
        }
    }

    func makeNSView(context: Context) -> DragView {
        DragView(frame: .zero)
    }

    func updateNSView(_ nsView: DragView, context: Context) {}
}

// MARK: - Self-Test Runner (`SerTerm --self-test`)

enum SelfTest {
    // Sample rows for the notch.json encoding check.
    static var sampleNotchItems: [NotchTaskItem] {
        let now = Date()
        func item(_ i: Int, _ p: String, _ t: String, _ m: String?, _ s: TaskState, _ d: String, _ min: Double) -> NotchTaskItem {
            NotchTaskItem(id: UUID(), index: i, project: p, tool: t, model: m, state: s, detail: d, since: now.addingTimeInterval(-min * 60))
        }
        return [
            item(1, "kelime", "Claude", "Opus 5.5", .question, "Soru: HomeView.swift dosyasını yeniden yazayım mı?", 1),
            item(2, "serterm", "Claude", "Opus 5.5", .working, "Düzenliyor: Notch.swift", 4),
            item(3, "aydinlatici", "Antigravity", nil, .working, "Çalışıyor", 1),
            item(5, "qgc", "Claude", "Haiku 5.5", .done, "Bitti: testler geçti, 3 dosya değişti", 12),
            item(7, "geminimcp", "Claude", "Sonnet 5.5", .idle, "Bekliyor", 60),
        ]
    }
    static var sampleNotchQuotas: [NotchQuota] {
        func g(_ l: String, _ r: Double) -> UsagePanelView.QuotaGauge { .init(label: l, remaining: r, tooltip: "") }
        return [
            NotchQuota(id: "c", title: "Claude", gauges: [g("5 saat", 82), g("Haftalık", 92)]),
            NotchQuota(id: "a", title: "Antigravity", gauges: [g("5 saat", 100), g("Haftalık", 20)]),
            NotchQuota(id: "x", title: "Codex", gauges: [g("5 saat", 100), g("Haftalık", 100)]),
        ]
    }

    private static var failures: [String] = []

    private static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        if !condition() {
            failures.append(message)
            fputs("FAIL: \(message)\n", stderr)
        }
    }

    static func runAllAndExit() -> Never {
        failures.removeAll()

        testClaudePathEncodingAndDetection()
        testShellQuoting()
        testProjectScanning()
        testAgyUsageParsing()
        testClaudeUsageSummation()
        testCodexTokenCountParsing()
        testCodexBarUsageParsing()
        testDirectUsageParsing()
        testUpdaterVersionCompare()
        testAIToolSettings()
        testGitStatusReader()
        testAntigravityHistoryDetection()
        testNewestFileDate()
        testNotchHookParsing()
        testNotchBridgeEncoding()
        testNotchURLParsing()
        testActiveTabColor()
        testRemoteHostPolicy()
        testRemoteSSHCommands()
        testRemoteProjectListing()
        testClipboardReadGuard()
        testNotchActivityDescription()
        testProcessCLIDetection()
        testThemesAndFontClamping()
        testToolLogoLoader()
        testV6ProjectsPanel()

        if failures.isEmpty {
            print("UmayWorks self-test passed (all checks OK).")
            exit(0)
        } else {
            fputs("UmayWorks self-test failed with \(failures.count) error(s).\n", stderr)
            exit(1)
        }
    }

    private static func testNotchHookParsing() {
        func parse(_ json: String) -> HookStatus? { TaskStatusHooks.parse(Data(json.utf8)) }
        expect(TaskStatusHooks.prettyModel("claude-opus-5-5") == "Opus 5.5", "prettyModel opus")
        expect(TaskStatusHooks.prettyModel("claude-sonnet-4-5-20250929") == "Sonnet 4.5", "prettyModel dated")
        expect(TaskStatusHooks.prettyModel("claude-haiku-5-5") == "Haiku 5.5", "prettyModel haiku")
        let edit = parse(#"{"hook_event_name":"PreToolUse","model":"claude-opus-5-5","tool_name":"Edit","tool_input":{"file_path":"/a/b/Notch.swift"}}"#)
        expect(edit == HookStatus(state: .working, detail: "Düzenliyor: Notch.swift", model: "Opus 5.5"), "PreToolUse Edit: \(String(describing: edit))")
        let ask = parse(#"{"hook_event_name":"PreToolUse","tool_name":"AskUserQuestion","tool_input":{"questions":[{"question":"Silelim mi?"}]}}"#)
        expect(ask?.state == .question && ask?.detail == "Soru: Silelim mi?", "AskUserQuestion is a question")
        let perm = parse(#"{"hook_event_name":"Notification","notification_type":"permission_prompt","message":"Claude needs your permission to use Bash"}"#)
        expect(perm?.state == .question, "permission prompt is a question")
        expect(parse(#"{"hook_event_name":"Notification","notification_type":"idle_prompt","message":"waiting"}"#) == nil, "idle_prompt ignored")
        let stop = parse(#"{"hook_event_name":"Stop","last_assistant_message":"Testler geçti.\nDetay"}"#)
        expect(stop == HookStatus(state: .done, detail: "Bitti: Testler geçti.", model: nil), "Stop: \(String(describing: stop))")
        expect(parse("not json") == nil && parse(#"{"hook_event_name":"SessionStart"}"#) == nil, "unknown input ignored")
        let settings = (try? JSONSerialization.jsonObject(with: Data(TaskStatusHooks.settingsJSON.utf8))) as? [String: Any]
        let hooks = settings?["hooks"] as? [String: Any]
        expect(Set(hooks?.keys.map { $0 } ?? []) == ["UserPromptSubmit", "PreToolUse", "Notification", "Stop"], "hook settings JSON valid")
    }

    private static func testNotchBridgeEncoding() {
        let samples = sampleNotchItems  // computed: fresh UUIDs on every access
        let flash = NotchFlash(item: samples[1], text: "başladı")
        let content = NotchBridge.content(items: samples, flash: flash, quotas: sampleNotchQuotas)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        guard let data = try? NotchBridge.encode(content, pid: 42, now: now),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            expect(false, "notch.json encodes to a JSON object")
            return
        }
        expect(json["version"] as? Int == 1 && json["pid"] as? Int == 42, "notch.json version and pid")
        expect(json["updatedAt"] as? String == "2027-01-15T08:00:00Z", "notch.json updatedAt is ISO-8601 UTC: \(json["updatedAt"] ?? "nil")")
        let items = json["items"] as? [[String: Any]] ?? []
        expect(items.compactMap { $0["state"] as? String } == ["question", "working", "working", "done", "idle"], "notch.json state strings")
        expect(items.first?["id"] as? String == samples[0].id.uuidString, "notch.json item id is the tab UUID")
        expect(items.count == 5 && items[2]["model"] == nil && items[1]["model"] as? String == "Opus 5.5", "notch.json nil model omitted")
        let flashJSON = json["flash"] as? [String: Any]
        expect(flashJSON?["id"] as? String == samples[1].id.uuidString && flashJSON?["text"] as? String == "başladı", "notch.json flash")
        let remaining = (json["quotas"] as? [[String: Any]] ?? []).flatMap { $0["gauges"] as? [[String: Any]] ?? [] }.compactMap { $0["remaining"] as? Double }
        expect(remaining == [0.82, 0.92, 1, 0.2, 1, 1], "notch.json remaining is a 0…1 share: \(remaining)")
        let noFlash = NotchBridge.content(items: [], flash: nil, quotas: [])
        let empty = (try? NotchBridge.encode(noFlash, pid: 1, now: now)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        expect(empty?["flash"] == nil && (empty?["items"] as? [Any])?.isEmpty == true, "notch.json without flash")
    }

    private static func testNotchActivityDescription() {
        expect(TaskStatusHooks.activity(tool: "Bash", input: ["command": "xcodebuild test -scheme x", "description": "Testleri çalıştırıyor"]) == "Testleri çalıştırıyor",
               "Bash shows Claude's description instead of the command")
        expect(TaskStatusHooks.activity(tool: "Bash", input: ["command": "ls -la"]) == "Komut: ls -la", "Bash without a description falls back to the command")
        expect(TaskStatusHooks.activity(tool: "Bash", input: ["command": "ls", "description": ""]) == "Komut: ls", "an empty description falls back too")
        expect(TaskStatusHooks.activity(tool: "Agent", input: ["description": "Kodu incele"]) == "Alt görev: Kodu incele", "Agent shows its description")
    }

    private static func testActiveTabColor() {
        expect(ActiveTabColor.hex(from: ActiveTabColor.color(from: "#FF8800")) == "#FF8800", "active tab color round-trips")
        for bad in ["", "FF8800", "#GG0000", "#FFF"] {
            expect(ActiveTabColor.color(from: bad) == .accentColor, "bad hex \"\(bad)\" falls back to accent")
        }
    }

    private static func testNotchURLParsing() {
        let id = UUID()
        func parse(_ s: String) -> UUID? { URL(string: s).flatMap(NotchBridge.tabID(from:)) }
        expect(parse("umayworks://tab/\(id.uuidString)") == id, "umayworks://tab/<UUID> parses")
        expect(parse("UMAYWORKS://TAB/\(id.uuidString.lowercased())") == id, "scheme/host case-insensitive, lowercase UUID ok")
        for bad in ["umayworks://tab/not-a-uuid", "umayworks://tab/", "umayworks://tab", "umayworks://tab/\(id.uuidString)/x",
                    "umayworks://tab//\(id.uuidString)", "umayworks://tab/\(id.uuidString)?x=1", "umayworks://tab/\(id.uuidString)#f",
                    "umayworks://user@tab/\(id.uuidString)", "umayworks://tab:80/\(id.uuidString)",
                    "umayworks://other/\(id.uuidString)", "http://tab/\(id.uuidString)"] {
            expect(parse(bad) == nil, "rejects \(bad)")
        }
    }

    private static func testNewestFileDate() {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("newest-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }
        let sub = root.appendingPathComponent("app/src")
        let skipped = root.appendingPathComponent("node_modules/pkg")
        try? fm.createDirectory(at: sub, withIntermediateDirectories: true)
        try? fm.createDirectory(at: skipped, withIntermediateDirectories: true)
        let old = Date().addingTimeInterval(-3 * 86_400)
        let edited = Date().addingTimeInterval(-60)
        fm.createFile(atPath: sub.appendingPathComponent("a.swift").path, contents: Data())
        fm.createFile(atPath: skipped.appendingPathComponent("x.js").path, contents: Data())
        try? fm.setAttributes([.modificationDate: edited], ofItemAtPath: sub.appendingPathComponent("a.swift").path)
        for dir in [sub, sub.deletingLastPathComponent(), root] {
            try? fm.setAttributes([.modificationDate: old], ofItemAtPath: dir.path)
        }
        let newest = ProjectScanner.newestFileDate(in: root)
        expect(newest.map { abs($0.timeIntervalSince(edited)) < 2 } ?? false, "newestFileDate finds nested edit, ignores node_modules")
    }

    private static func testAntigravityHistoryDetection() {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("agy-last-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        try? Data(#"{"/Users/example/Projeler/app": "5d2f082d"}"#.utf8).write(to: file)
        expect(Launcher.hasPriorAntigravitySession(for: "/Users/example/Projeler/app/", cacheFile: file),
               "agy history must match the folder (trailing slash ignored)")
        expect(!Launcher.hasPriorAntigravitySession(for: "/Users/example/Projeler/other", cacheFile: file),
               "Folder without agy history must start a new session")
        expect(!Launcher.hasPriorAntigravitySession(for: "/x", cacheFile: file.appendingPathExtension("missing")),
               "Missing agy cache means no history")
    }

    private static func testGitStatusReader() {
        let fm = FileManager.default
        let repo = fm.temporaryDirectory.appendingPathComponent("umay-git-\(UUID().uuidString)")
        let remote = fm.temporaryDirectory.appendingPathComponent("umay-remote-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: repo); try? fm.removeItem(at: remote) }
        try? fm.createDirectory(at: repo, withIntermediateDirectories: true)
        func git(_ args: String...) {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
            p.arguments = ["-C", repo.path, "-c", "user.name=t", "-c", "user.email=t@example.com"] + args
            p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
            try? p.run(); p.waitUntilExit()
        }
        expect(GitStatusReader.read(path: repo.path) == nil, "Folder without .git is not a repo")
        git("init", "-q")
        expect(GitStatusReader.read(path: repo.path)?.state == .noCommits, "Fresh repo has no commits")
        try? Data("a".utf8).write(to: repo.appendingPathComponent("a.txt"))
        git("add", "."); git("commit", "-qm", "a")
        expect(GitStatusReader.read(path: repo.path)?.state == .noRemote, "Committed repo without remote")
        git("init", "-q", "--bare", remote.path)
        git("remote", "add", "origin", remote.path)
        expect(GitStatusReader.read(path: repo.path)?.unpushed == 1, "One commit not on any remote")
        git("push", "-q", "origin", "HEAD:refs/heads/main")
        expect(GitStatusReader.read(path: repo.path)?.state == .clean, "Pushed repo is clean")
        try? Data("b".utf8).write(to: repo.appendingPathComponent("b.txt"))
        let dirty = GitStatusReader.read(path: repo.path)
        expect(dirty?.state == .dirty && dirty?.changes == 1, "Untracked file counts as a change")
    }

    private static func testAIToolSettings() {
        var raw = ""
        expect(AIToolSettings.all.allSatisfy { AIToolSettings.isEnabled($0, disabled: raw) }, "All tools on by default")
        raw = AIToolSettings.setting(.claude, enabled: false, in: raw)
        expect(!AIToolSettings.isEnabled(.claude, disabled: raw) && AIToolSettings.isEnabled(.codex, disabled: raw),
               "Disabling Claude only affects Claude")
        expect(AIToolSettings.preferredLaunchKind(disabled: raw) == .antigravity, "Claude off: double-click uses Antigravity")
        raw = AIToolSettings.setting(.antigravity, enabled: false, in: raw)
        expect(AIToolSettings.preferredLaunchKind(disabled: raw) == nil, "Both off: double-click opens a terminal")
        raw = AIToolSettings.setting(.claude, enabled: true, in: raw)
        expect(raw == "antigravity", "Re-enabling removes the entry, got \(raw)")
    }

    private static func testUpdaterVersionCompare() {
        expect(Updater.isNewer("1.2.0", than: "1.1.0"), "1.2.0 must be newer than 1.1.0")
        expect(Updater.isNewer("1.10.0", than: "1.9.2"), "Numeric compare: 1.10.0 > 1.9.2")
        expect(Updater.isNewer("v1.1.1\n", than: "1.1"), "Tolerates v prefix, newline, short local")
        expect(!Updater.isNewer("1.1.0", than: "1.1.0"), "Same version is not newer")
        expect(!Updater.isNewer("1.0.9", than: "1.1.0"), "Older remote is not newer")
        expect(!Updater.isNewer("<html>", than: "1.1.0"), "Garbage remote must not trigger an update")
    }

    private static func testDirectUsageParsing() {
        let claude = Data(#"{"five_hour":{"utilization":19.7,"resets_at":"2026-12-09T21:39:59.827628+00:00"},"seven_day":{"utilization":4.4,"resets_at":"2026-12-14T08:59:59+00:00"},"seven_day_opus":null}"#.utf8)
        let cw = DirectUsageService.parseClaudeUsage(claude) ?? []
        expect(cw.count == 2, "Claude oauth usage: expected 2 windows, got \(cw.count)")
        expect(cw.first?.windowMinutes == 300 && cw.first?.usedPercent == 19.7, "Claude 5h window parsed wrong")
        expect(cw.last?.windowMinutes == 10080 && cw.last?.resetDate != nil, "Claude weekly window parsed wrong")

        let codex: [String: Any] = ["id": 2, "result": ["rateLimits": [
            "primary": ["usedPercent": 0, "windowDurationMins": 300, "resetsAt": 1796866601],
            "secondary": ["usedPercent": 6, "windowDurationMins": 10080, "resetsAt": 1796968810],
        ]]]
        let xw = DirectUsageService.parseCodexRateLimits(codex) ?? []
        expect(xw.count == 2, "Codex rateLimits: expected 2 windows, got \(xw.count)")
        expect(xw.last?.usedPercent == 6 && xw.last?.resetDate == Date(timeIntervalSince1970: 1796968810),
               "Codex weekly window parsed wrong")
        expect(DirectUsageService.parseClaudeUsage(Data("{}".utf8))?.isEmpty == true, "Empty Claude body must give no windows")
    }

    private static func testClaudePathEncodingAndDetection() {
        let encoded1 = Launcher.encodeClaudeProjectPath("/Users/example/Projeler/yeniprojeler/serterm")
        expect(
            encoded1 == "-Users-example-Projeler-yeniprojeler-serterm",
            "Expected standard path encoding, got: \(encoded1)"
        )

        let encoded2 = Launcher.encodeClaudeProjectPath("/Users/dev/My App_v1.2 (test)/")
        expect(
            encoded2 == "-Users-dev-My-App-v1-2--test-",
            "Expected non-alphanumeric chars replaced with '-', got: \(encoded2)"
        )

        let fm = FileManager.default
        let tempClaude = fm.temporaryDirectory.appendingPathComponent("serterm-claude-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempClaude) }

        do {
            try fm.createDirectory(at: tempClaude, withIntermediateDirectories: true)
            let lowercaseSessionDir = tempClaude.appendingPathComponent("-users-serhad-projeler-my-app", isDirectory: true)
            try fm.createDirectory(at: lowercaseSessionDir, withIntermediateDirectories: true)

            let found = Launcher.hasPriorClaudeSession(
                for: "/Users/Serhad/Projeler/My App",
                claudeProjectsDir: tempClaude
            )
            expect(found, "Expected case-insensitive Claude session match to succeed")

            let missing = Launcher.hasPriorClaudeSession(
                for: "/Users/Serhad/Projeler/Other App",
                claudeProjectsDir: tempClaude
            )
            expect(!missing, "Expected missing Claude session to return false")
        } catch {
            expect(false, "Failed to set up temp Claude test directory: \(error)")
        }
    }

    private static func testRemoteHostPolicy() {
        let never: (String) -> Bool = { _ in false }
        for u in ["alice", "a.b_c-d", "User1"] { expect(RemoteHostPolicy.isValidUser(u), "user ok: \(u)") }
        for u in ["", "-oProxyCommand=x", "a b", "a@b", "a;b", "$(id)", "ü", "a\nb", "a\u{202E}b", String(repeating: "a", count: 65)] {
            expect(!RemoteHostPolicy.isValidUser(u), "user rejected: \(u.debugDescription)")
        }
        for h in ["air.local", "MacBook-Air.local", "192.168.1.5", "10.0.0.1", "172.16.0.1", "172.31.255.255",
                  "169.254.1.1", "fe80::1", "fe80::1%en0", "fd12:3456::1", "100.64.0.1", "100.85.1.2", "100.127.255.255",
                  "fd7a:115c:a1e0::1"] {
            expect(RemoteHostPolicy.isAllowedHost(h, isKnown: never), "host ok: \(h)")
        }
        for h in ["", "8.8.8.8", "172.32.0.1", "100.63.255.255", "100.128.0.1", "100.100.100.100.local.x", "127.0.0.1", "::1", "2001:db8::1", "evil.example", "air.local.evil.example",
                  "-oProxyCommand=sh", "-air.local", "air.-x.local", "air.local;id", "a|b.local", "a&b.local", "$(id).local",
                  "`id`.local", "air\n.local", "air\r.local", "air\u{202E}.local", "air\u{2066}.local", "local", ".local",
                  "a..local", "x.local%en0", "fd12::1%en0", "air local", "u@air.local", "air.local:22"] {
            expect(!RemoteHostPolicy.isAllowedHost(h, isKnown: never), "host rejected: \(h.debugDescription)")
        }
        expect(RemoteHostPolicy.isAllowedHost("build.example", isKnown: { $0 == "build.example" }), "known_hosts entry allowed")
        expect(!RemoteHostPolicy.isAllowedHost("-oProxyCommand=x", isKnown: { _ in true }), "known_hosts never admits an option")
        expect(RemoteHostPolicy.normalize("Air.Local.") == "air.local", "trailing dot dropped, lowercased")
    }

    private static func testRemoteSSHCommands() {
        let dir = "/Users/x/it's \"q\" ;|&$()`id`\n!\\ \u{202E}ğ"
        let target = RemoteTarget(user: "u", host: "air.local", directory: dir, mode: .claude)
        for args in [RemoteSSH.listArguments(user: "u", host: "air.local"), RemoteSSH.sessionArguments(target)] {
            let i = args.firstIndex(of: "--")
            expect(i != nil && args[i! + 1] == "u@air.local", "-- right before the target")
            for opt in ["ForwardAgent=no", "ForwardX11=no", "ClearAllForwardings=yes", "StrictHostKeyChecking=yes"] {
                expect(args.firstIndex(of: opt).map { $0 > 0 && args[$0 - 1] == "-o" } == true, "ssh option \(opt)")
            }
            expect(!args.contains { $0.contains("StrictHostKeyChecking=no") || $0.contains("accept-new") }, "no host key auto-accept")
        }
        let b64 = Data(dir.utf8).base64EncodedString()
        for mode in RemoteTarget.Mode.allCases {
            let cmd = RemoteSSH.remoteCommand(directory: dir, mode: mode)
            let body = cmd.drop { $0 != "'" }.dropFirst().prefix { $0 != "'" }
            expect(cmd.hasPrefix("/bin/sh -c '") && cmd.hasSuffix("'") && cmd.filter { $0 == "'" }.count == 2, "remote command \(mode): one single-quoted body")
            expect(!body.contains("!") && !body.contains("\\") && !body.contains("\n"), "remote body \(mode) safe for fish/tcsh")
            expect(body.contains(" \(b64) ") && body.contains(mode.command ?? "exec /bin/zsh -l"), "remote body \(mode) runs its tool")
            expect(body.contains("unlock-keychain") == (mode == .claude || mode == .claudeContinue), "remote body \(mode): keychain unlock only for Claude")
            let rc = RemoteSSH.remoteCommand(directory: dir, mode: mode, remoteControl: true)
            expect(rc.contains("--remote-control") == (mode == .claude || mode == .claudeContinue) && !rc.contains("!") && rc.filter { $0 == "'" }.count == 2,
                   "remote body \(mode): --remote-control only for Claude, still safe")
            expect(!body.contains("--remote-control"), "remote body \(mode): no --remote-control unless asked")
        }
        expect(b64.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "+/=".contains($0)) }, "folder only as base64")
        let projects = [RemoteProject(path: "/Users/a/Çiçek App", lastUsed: .now), RemoteProject(path: "/Users/a/other", lastUsed: .now)]
        expect(SidebarRemoteProjects.filter(projects, query: " cicek ").map(\.name) == ["Çiçek App"], "remote search: case/diacritic-insensitive")
        expect(SidebarRemoteProjects.filter(projects, query: "").count == 2, "remote search: empty query shows all")
        // The decoding half of the remote script, run locally, gives back the exact folder.
        expect(run("/bin/sh", ["-c", "printf %s \(b64) | /usr/bin/base64 -D"]) == Data(dir.utf8), "base64 -D round-trips the folder")
        for script in [RemoteSSH.sessionWrapper, RemoteSSH.setupWrapper, RemoteSSH.listScript] {
            expect(run("/bin/sh", ["-n", "-c", script]) != nil, "wrapper script parses")
        }
        let samples = ["a'b", "'\u{301}x", "e\u{301}'", "it's \"ok\" $HOME `id` \\"]
        for sample in samples {
            expect(run("/bin/sh", ["-c", "printf %s " + Launcher.shellQuote(sample)]) == Data(sample.utf8), "shellQuote round-trips \(sample.debugDescription)")
        }
    }

    private static func testRemoteProjectListing() {
        let parsed = RemoteSSH.parseProjectList("100\t/a/old\n300\t/b/new/\nx\t/bad\n200\trelative\n50\t/a/old\n10\t/evil\u{202E}gpj\n5\t/ctl\u{7}x\nnoTab\n")
        expect(parsed.map(\.path) == ["/b/new", "/a/old"], "parse: newest first, deduped, bad lines dropped: \(parsed.map(\.path))")
        expect(parsed.last?.lastUsed == Date(timeIntervalSince1970: 100), "parse keeps newest mtime per path")
        expect(RemoteSSH.classify(exitCode: 0, stdout: "", stderr: "") == .noProjects, "classify: empty")
        expect(RemoteSSH.classify(exitCode: 255, stdout: "", stderr: "u@h: Permission denied (publickey,password).") == .needsSetup, "classify: auth")
        expect(RemoteSSH.classify(exitCode: 255, stdout: "", stderr: "Host key verification failed.") == .needsSetup, "classify: unknown host")
        expect(RemoteSSH.classify(exitCode: 255, stdout: "", stderr: "@ WARNING: REMOTE HOST IDENTIFICATION HAS CHANGED! @\nHost key verification failed.") == .hostKeyChanged, "classify: key changed wins")
        expect(RemoteSSH.classify(exitCode: 255, stdout: "", stderr: "ssh: connect to host h port 22: Operation timed out") == .unreachable, "classify: timeout")
        expect(RemoteSSH.classify(exitCode: 255, stdout: "", stderr: "ssh: Could not resolve hostname h: nodename nor servname provided") == .unreachable, "classify: resolve")

        // The listing script against a fake home: only `projects` keys leave the file, missing folders are skipped.
        let fm = FileManager.default
        let home = fm.temporaryDirectory.appendingPathComponent("umayworks-remote-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: home) }
        let p1 = home.appendingPathComponent("p 1").path, p2 = home.appendingPathComponent("p2").path
        try? fm.createDirectory(atPath: p1, withIntermediateDirectories: true)
        try? fm.createDirectory(atPath: p2, withIntermediateDirectories: true)
        let json = #"{"oauthAccount":{"emailAddress":"SECRET-MAIL"},"projects":{"\#(p1)":{"mcpServers":{"x":{"env":{"T":"SECRET-TOKEN"}}}},"/nonexistent/z":{}}}"#
        fm.createFile(atPath: home.appendingPathComponent(".claude.json").path, contents: Data(json.utf8))
        let out = run("/bin/sh", ["-s"], stdin: RemoteSSH.listScript, env: ["HOME": home.path, "PATH": "/usr/bin:/bin"]).map { String(decoding: $0, as: UTF8.self) } ?? ""
        expect(RemoteSSH.parseProjectList(out).map(\.path) == [p1], "list script: projects keys only, existing folders: \(out.debugDescription)")
        expect(!out.contains("SECRET") && !out.contains("nonexistent"), "list script leaks nothing else from ~/.claude.json")
        // Fallback without ~/.claude.json: cwd of the newest session file.
        try? fm.removeItem(atPath: home.appendingPathComponent(".claude.json").path)
        let sessions = home.appendingPathComponent(".claude/projects/enc")
        try? fm.createDirectory(at: sessions, withIntermediateDirectories: true)
        fm.createFile(atPath: sessions.appendingPathComponent("s.jsonl").path, contents: Data(#"{"type":"x","cwd":"\#(p2)","message":"SECRET"}"#.utf8))
        let out2 = run("/bin/sh", ["-s"], stdin: RemoteSSH.listScript, env: ["HOME": home.path, "PATH": "/usr/bin:/bin"]).map { String(decoding: $0, as: UTF8.self) } ?? ""
        expect(RemoteSSH.parseProjectList(out2).map(\.path) == [p2] && !out2.contains("SECRET"), "list script fallback reads cwd only: \(out2.debugDescription)")
    }

    private static func testClipboardReadGuard() {
        let (guarded, leaky) = MainActor.assumeIsolated { (ClipboardReadGuard.selfTest(), ClipboardReadGuard.selfTest(leakForTest: true)) }
        expect(guarded.contains("\u{1b}[?") && !guarded.contains("]52;"), "OSC 52 clipboard read gets no reply: \(guarded.debugDescription)")
        expect(leaky.contains("]52;"), "control: the test sees an OSC 52 reply when reads are allowed: \(leaky.debugDescription)")
    }

    /// Runs a tool; stdout on exit 0, else nil.
    private static func run(_ path: String, _ args: [String], stdin: String? = nil, env: [String: String]? = nil) -> Data? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        if let env { p.environment = env }
        let out = Pipe(), input = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        p.standardInput = stdin == nil ? FileHandle.nullDevice : input
        guard (try? p.run()) != nil else { return nil }
        if let stdin {
            input.fileHandleForWriting.write(Data(stdin.utf8))
            try? input.fileHandleForWriting.close()
        }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return p.terminationStatus == 0 ? data : nil
    }

    private static func testShellQuoting() {
        let samples = [
            "/Users/dev/simple",
            "/Users/dev/My Project Folder",
            "/Users/dev/O'Reilly's \"Quotes\" & $HOME `uname`",
            "path with ; rm -rf / && $(echo nope)"
        ]

        expect(
            Launcher.shellQuote("/Users/dev/My Project") == "'/Users/dev/My Project'",
            "Expected basic space quoting"
        )
        expect(
            Launcher.shellQuote("it's \"ok\"") == "'it'\\''s \"ok\"'",
            "Expected embedded single-quote escaping"
        )

        for sample in samples {
            let quoted = Launcher.shellQuote(sample)
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = ["-c", "printf '%s' \(quoted)"]
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            do {
                try process.run()
                process.waitUntilExit()
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                let output = String(data: data, encoding: .utf8)
                expect(
                    process.terminationStatus == 0 && output == sample,
                    "Shell round-trip failed for sample <\(sample)>, got <\(output ?? "nil")>"
                )
            } catch {
                expect(false, "Failed to invoke /bin/sh during quoting self-test: \(error)")
            }
        }

        let dir = "/Users/dev/It's a \"Dir\""
        let spec = Launcher.commandLaunchSpec(
            binaryPath: "/usr/local/bin/claude",
            arguments: ["--continue"],
            directory: dir,
            shell: "/bin/zsh"
        )
        expect(spec.executable == "/bin/zsh", "Expected login shell executable")
        expect(spec.arguments.count == 3 && spec.arguments[0] == "-l" && spec.arguments[1] == "-c", "Expected -l -c args")
        let script = spec.arguments[2]
        expect(script.contains(Launcher.shellQuote(dir)), "Command script must safely quote directory")
        expect(script.contains("exec '/bin/zsh' -l"), "Command script must keep shell open with exec -l")
    }

    private static func testProjectScanning() {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("serterm-scan-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempRoot) }

        do {
            let groupA = tempRoot.appendingPathComponent("groupA", isDirectory: true)
            let alpha = groupA.appendingPathComponent("alpha", isDirectory: true)
            let beta = groupA.appendingPathComponent("beta", isDirectory: true)
            let hiddenChild = groupA.appendingPathComponent(".hidden-child", isDirectory: true)

            let hiddenParent = tempRoot.appendingPathComponent(".hidden-parent", isDirectory: true)
            let secret = hiddenParent.appendingPathComponent("secret", isDirectory: true)

            let standaloneGit = tempRoot.appendingPathComponent("standalone-git", isDirectory: true)
            let standaloneGitDir = standaloneGit.appendingPathComponent(".git", isDirectory: true)
            let standaloneInternalSub = standaloneGit.appendingPathComponent("Sources", isDirectory: true)

            let standaloneManifest = tempRoot.appendingPathComponent("standalone-manifest", isDirectory: true)
            let emptyCategory = tempRoot.appendingPathComponent("empty-category", isDirectory: true)

            for dir in [alpha, beta, hiddenChild, secret, standaloneGitDir, standaloneInternalSub, standaloneManifest, emptyCategory] {
                try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            }
            try "// swift".write(
                to: standaloneManifest.appendingPathComponent("Package.swift"),
                atomically: true,
                encoding: .utf8
            )

            let now = Date()
            try fm.setAttributes([.modificationDate: now.addingTimeInterval(-3600)], ofItemAtPath: alpha.path)
            try fm.setAttributes([.modificationDate: now.addingTimeInterval(-60)], ofItemAtPath: beta.path)
            try fm.setAttributes([.modificationDate: now.addingTimeInterval(-120)], ofItemAtPath: standaloneGit.path)
            try fm.setAttributes([.modificationDate: now.addingTimeInterval(-7200)], ofItemAtPath: standaloneManifest.path)
            try fm.setAttributes([.modificationDate: now.addingTimeInterval(-7200)], ofItemAtPath: standaloneManifest.appendingPathComponent("Package.swift").path)

            let groups = ProjectScanner.scan(root: tempRoot)
            let allProjects = groups.flatMap(\.projects)
            let names = Set(allProjects.map(\.name))

            expect(names == ["alpha", "beta", "standalone-git", "standalone-manifest"],
                   "Unexpected scanned project set: \(names)")
            expect(!names.contains(".hidden-child") && !names.contains("secret"),
                   "Hidden directories must be skipped")
            expect(!names.contains("Sources"),
                   "Internal subdirectories of depth-1 projects must not be listed")

            let groupAResult = groups.first(where: { $0.parentName == "groupA" })
            expect(groupAResult != nil, "Expected groupA to exist")
            expect(groupAResult?.projects.map(\.name) == ["beta", "alpha"],
                   "Expected groupA projects sorted newest first, got: \(groupAResult?.projects.map(\.name) ?? [])")

            expect(groups.first?.parentName == "groupA",
                   "Expected groupA first (contains newest project beta)")

            let filtered = ProjectScanner.filter(groups: groups, query: "STANDALONE")
            let filteredNames = Set(filtered.flatMap(\.projects).map(\.name))
            expect(filteredNames == ["standalone-git", "standalone-manifest"],
                   "Expected case-insensitive search filter match, got: \(filteredNames)")
        } catch {
            expect(false, "Failed to run project scanning self-test: \(error)")
        }
    }

    private static func testAgyUsageParsing() {
        let sample = """
        Claude / GPT\tFive Hour Limit Remaining\t42%\t2026-12-09T03:12:00Z
        Claude / GPT\tWeekly Limit Remaining\t85%\t2026-12-12T00:00:00Z
        Gemini Unused\tFive Hour Limit Remaining\t100%\t1970-01-01T00:00:00Z
        Gemini Unused\tWeekly Limit Remaining\t100%\t1970-01-01T00:00:00Z
        Gemini Active\tFive Hour Limit Remaining\t91%\t2026-12-09T01:30:00Z
        Gemini Active\tWeekly Limit Remaining\t70%\t2026-12-14T12:00:00Z
        """

        let parsed = AntigravityUsageService.parseOutput(sample)
        expect(parsed.parsedRowCount == 6, "Expected 6 parsed agy usage rows, got \(parsed.parsedRowCount)")
        expect(parsed.groups.count == 2, "Expected unused 1970/100% group to be hidden (2 visible), got \(parsed.groups.count)")

        if let first = parsed.groups.first {
            expect(first.name == "Claude / GPT", "Unexpected first agy group: \(first.name)")
            expect(first.fiveHour?.percentRemaining == 42, "Expected 42% five-hour remaining")
            expect(first.weekly?.percentRemaining == 85, "Expected 85% weekly remaining")

            let refNow = UsageFormatter.parseISO8601("2026-12-09T00:00:00Z")!
            if let resetDate = first.fiveHour?.resetDate {
                let resetStr = UsageFormatter.relativeResetString(for: resetDate, relativeTo: refNow)
                expect(resetStr == "3 sa 12 dk sonra sıfırlanır",
                       "Expected '3 sa 12 dk sonra sıfırlanır', got '\(resetStr ?? "nil")'")
            } else {
                expect(false, "Expected parsed five-hour reset date")
            }
        }

        expect(!parsed.groups.contains(where: { $0.name == "Gemini Unused" }),
               "Expected unused 1970-01-01T00:00:00Z 100% group to be hidden")
    }

    private static func testClaudeUsageSummation() {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("serterm-claude-usage-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempRoot) }

        do {
            let projA = tempRoot.appendingPathComponent("-Users-dev-alpha", isDirectory: true)
            let projB = tempRoot.appendingPathComponent("-Users-dev-beta", isDirectory: true)
            try fm.createDirectory(at: projA, withIntermediateDirectories: true)
            try fm.createDirectory(at: projB, withIntermediateDirectories: true)

            let now = Date()
            let iso = ISO8601DateFormatter()
            iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]

            let t1h = iso.string(from: now.addingTimeInterval(-3600))
            let t2d = iso.string(from: now.addingTimeInterval(-2 * 86400))
            let t10d = iso.string(from: now.addingTimeInterval(-10 * 86400))

            let fileA = projA.appendingPathComponent("session-a.jsonl")
            let contentA = """
            {"timestamp":"\(t1h)","message":{"role":"assistant","usage":{"input_tokens":1000,"output_tokens":200,"cache_creation_input_tokens":300,"cache_read_input_tokens":500}}}
            {"timestamp":"\(t2d)","message":{"role":"assistant","usage":{"input_tokens":4000,"output_tokens":800,"cache_creation_input_tokens":0,"cache_read_input_tokens":200}}}
            {"timestamp":"\(t10d)","message":{"role":"assistant","usage":{"input_tokens":999999,"output_tokens":999999}}}
            {"timestamp":"\(t1h)","type":"user","message":{"role":"user","content":"hello"}}
            not valid json at all
            """
            try contentA.write(to: fileA, atomically: true, encoding: .utf8)

            let fileB = projB.appendingPathComponent("session-b.jsonl")
            let contentB = """
            {"timestamp":"\(t1h)","message":{"role":"assistant","usage":{"input_tokens":500,"output_tokens":100,"cache_creation_input_tokens":50,"cache_read_input_tokens":350}}}
            """
            try contentB.write(to: fileB, atomically: true, encoding: .utf8)

            let scanner = ClaudeUsageScanner()
            let state1 = scanner.scan(projectsDir: tempRoot, now: now)
            guard case .available(let data1) = state1 else {
                expect(false, "Expected available Claude usage, got \(state1)")
                return
            }

            // 5h window: fileA(1000+200+300+500 = 2000) + fileB(500+100+50+350 = 1000) = 3000; output = 300
            expect(data1.last5Hours.totalTokens == 3000,
                   "Expected 5h total 3000, got \(data1.last5Hours.totalTokens)")
            expect(data1.last5Hours.outputTokens == 300,
                   "Expected 5h output 300, got \(data1.last5Hours.outputTokens)")

            // 7d window: 3000 + fileA_2d(4000+800+0+200 = 5000) = 8000; output = 1100; 10d entry excluded
            expect(data1.last7Days.totalTokens == 8000,
                   "Expected 7d total 8000, got \(data1.last7Days.totalTokens)")
            expect(data1.last7Days.outputTokens == 1100,
                   "Expected 7d output 1100, got \(data1.last7Days.outputTokens)")
            expect(scanner.cachedFileCount() == 2,
                   "Expected 2 cached Claude JSONL files, got \(scanner.cachedFileCount())")

            // Cached re-scan should return identical totals.
            let state2 = scanner.scan(projectsDir: tempRoot, now: now)
            expect(state2 == state1, "Expected cached Claude rescan to match")

            // Compact number formatting checks.
            expect(UsageFormatter.compactTokenCount(850) == "850", "Compact 850 failed")
            expect(UsageFormatter.compactTokenCount(1_200_000) == "1.2M", "Compact 1.2M failed")
            expect(UsageFormatter.compactTokenCount(48_300) == "48.3K", "Compact 48.3K failed")
        } catch {
            expect(false, "Failed Claude usage self-test: \(error)")
        }
    }

    private static func testCodexTokenCountParsing() {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("serterm-codex-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempRoot) }

        // 1. Missing ~/.codex -> .notInstalled
        let missingDir = tempRoot.appendingPathComponent("missing-codex", isDirectory: true)
        expect(CodexUsageService.scan(codexDir: missingDir) == .notInstalled,
               "Expected .notInstalled when ~/.codex is missing")

        do {
            let codexDir = tempRoot.appendingPathComponent(".codex", isDirectory: true)
            let dayDir = codexDir.appendingPathComponent("sessions/2026/12/08", isDirectory: true)
            try fm.createDirectory(at: dayDir, withIntermediateDirectories: true)

            // 2. Null rate_limits
            let nullLimitsFile = dayDir.appendingPathComponent("rollout-null.jsonl")
            let nullContent = """
            {"timestamp":"2026-12-08T10:00:00Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":42500}},"rate_limits":{"primary":null,"secondary":null}}}
            """
            try nullContent.write(to: nullLimitsFile, atomically: true, encoding: .utf8)

            let stateNull = CodexUsageService.scan(codexDir: codexDir)
            if case .available(let d) = stateNull {
                expect(d.totalTokens == 42_500, "Expected total_tokens 42500, got \(String(describing: d.totalTokens))")
                expect(d.primaryRateLimit == nil && d.secondaryRateLimit == nil,
                       "Expected nil primary and secondary rate limits")
            } else {
                expect(false, "Expected available Codex state for null rate_limits, got \(stateNull)")
            }

            // 3. Non-null rate_limits in a newer file
            let activeLimitsFile = dayDir.appendingPathComponent("rollout-active.jsonl")
            let activeContent = """
            {"timestamp":"2026-12-08T11:00:00Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":12000}},"rate_limits":null}}
            {"timestamp":"2026-12-08T12:00:00Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":185000}},"rate_limits":{"primary":{"used_percent":35.0,"window_minutes":300,"resets_at":1796800000},"secondary":{"used_percent":12.5,"window_minutes":10080}}}}
            """
            try activeContent.write(to: activeLimitsFile, atomically: true, encoding: .utf8)
            try fm.setAttributes([.modificationDate: Date().addingTimeInterval(-60)], ofItemAtPath: nullLimitsFile.path)
            try fm.setAttributes([.modificationDate: Date()], ofItemAtPath: activeLimitsFile.path)

            let stateActive = CodexUsageService.scan(codexDir: codexDir)
            if case .available(let d) = stateActive {
                expect(d.totalTokens == 185_000, "Expected latest total_tokens 185000, got \(String(describing: d.totalTokens))")
                expect(d.primaryRateLimit?.remainingPercent == 65.0,
                       "Expected primary remaining 65%, got \(String(describing: d.primaryRateLimit?.remainingPercent))")
                expect(d.secondaryRateLimit?.remainingPercent == 87.5,
                       "Expected secondary remaining 87.5%, got \(String(describing: d.secondaryRateLimit?.remainingPercent))")
            } else {
                expect(false, "Expected available Codex state for non-null rate_limits, got \(stateActive)")
            }
        } catch {
            expect(false, "Failed Codex usage self-test: \(error)")
        }
    }

    private static func testCodexBarUsageParsing() {
        // Embedded copy of Tests/fixtures/codexbar-usage.json (never read from disk at runtime).
        let fixtureJSON = #"""
        [
         {
          "version": "0.174.0",
          "provider": "codex",
          "pace": {
           "secondary": {
            "expectedUsedPercent": 66,
            "stage": "farBehind",
            "summary": "61% in reserve | Expected 66% used | Lasts until reset | 1.5\u00d7 headroom",
            "deltaPercent": -61,
            "willLastToReset": true
           }
          },
          "credits": {
           "events": [],
           "balanceIsWorkspace": false,
           "remaining": 0,
           "updatedAt": "2026-12-08T21:23:30Z",
           "creditsAvailable": false,
           "balanceReadSucceeded": true
          },
          "source": "oauth",
          "usage": {
           "updatedAt": "2026-12-08T21:23:30Z",
           "identity": {
            "accountEmail": "user@example.com",
            "loginMethod": "plus",
            "providerID": "codex"
           },
           "loginMethod": "plus",
           "planObservation": {
            "source": "usage_response",
            "observedAt": "2026-12-08T21:23:30Z",
            "rawPlan": "plus"
           },
           "dataConfidence": "exact",
           "accountEmail": "user@example.com",
           "secondary": {
            "resetsAt": "2026-12-11T06:00:10Z",
            "usedPercent": 5,
            "resetDescription": "Dec 11 at 9:00\u202fAM",
            "windowMinutes": 10080
           },
           "providerCost": {
            "period": "Extra usage",
            "limit": 0,
            "balanceUpdatedAt": "2026-12-08T21:23:30Z",
            "used": 0,
            "currencyCode": "Credits",
            "updatedAt": "2026-12-08T21:23:30Z"
           },
           "codexResetCredits": {
            "credits": [
             {
              "granted_at": "2026-11-12T21:19:03Z",
              "reset_type": "codex_rate_limits",
              "title": "Tam s\u0131f\u0131rlama (Haftal\u0131k + 5 saatlik)",
              "status": "available",
              "expires_at": "2026-12-12T21:19:03Z",
              "id": "codex-reset-credit-v1-3aaa1ca66276226da34e6e17c499b58faab89ddf2a0aabebde2f93aae1650703",
              "description": "Codex'i kulland\u0131\u011f\u0131n i\u00e7in te\u015fekk\u00fcrler! \u0130\u015flem limitini bir kez \u00fccretsiz yenileme hakk\u0131 kazand\u0131n."
             },
             {
              "granted_at": "2026-11-26T04:44:35Z",
              "reset_type": "codex_rate_limits",
              "title": "Tam s\u0131f\u0131rlama (Haftal\u0131k + 5 saatlik)",
              "status": "available",
              "expires_at": "2026-12-26T04:44:35Z",
              "id": "codex-reset-credit-v1-39b674b0dc6f72a0ceb121641dc8cd38ab31e1d13686b9dcf57d020360adc8e6",
              "description": "Codex'i kulland\u0131\u011f\u0131n i\u00e7in te\u015fekk\u00fcrler! \u0130\u015flem limitini bir kez \u00fccretsiz yenileme hakk\u0131 kazand\u0131n."
             }
            ],
            "availableCount": 2,
            "updatedAt": "2026-12-08T21:23:30Z"
           },
           "primary": {
            "resetsAt": "2026-12-09T02:23:29Z",
            "usedPercent": 0,
            "resetDescription": "5:23\u202fAM",
            "windowMinutes": 300
           },
           "tertiary": null
          },
          "rateWindowLabels": {
           "primary": "Session",
           "secondary": "Weekly"
          },
          "resetCredits": {
           "nextExpiresAt": "2026-12-12T21:19:03Z",
           "available": 2
          }
         },
         {
          "pace": {
           "primary": {
            "summary": "7% in reserve | Expected 15% used | Lasts until reset",
            "stage": "behind",
            "willLastToReset": true,
            "deltaPercent": -7,
            "expectedUsedPercent": 15
           },
           "secondary": {
            "summary": "21% in reserve | Expected 22% used | Lasts until reset",
            "stage": "farBehind",
            "willLastToReset": true,
            "deltaPercent": -21,
            "expectedUsedPercent": 22
           }
          },
          "provider": "claude",
          "source": "claude",
          "usage": {
           "updatedAt": "2026-12-08T21:23:39Z",
           "identity": {
            "providerID": "claude",
            "accountEmail": "user@example.com",
            "loginMethod": "Pro"
           },
           "loginMethod": "Pro",
           "dataConfidence": "percentOnly",
           "accountEmail": "user@example.com",
           "secondary": {
            "resetDescription": "Resets Dec 14 at 12pm (Europe/Istanbul)",
            "usedPercent": 1,
            "resetsAt": "2026-12-14T09:00:00Z",
            "windowMinutes": 10080
           },
           "primary": {
            "resetDescription": "Resets 4:40am (Europe/Istanbul)",
            "usedPercent": 8,
            "resetsAt": "2026-12-09T01:40:00Z",
            "windowMinutes": 300
           },
           "tertiary": null
          },
          "rateWindowLabels": {
           "primary": "Session",
           "secondary": "Weekly"
          }
         },
         {
          "provider": "gemini",
          "source": "auto",
          "error": {
           "kind": "provider",
           "code": 1,
           "message": "Not logged in to Gemini. Run 'gemini' in Terminal to authenticate."
          }
         },
         {
          "provider": "antigravity",
          "source": "cli",
          "usage": {
           "primary": {
            "resetDescription": "You have used some of your weekly limit, it will fully refresh in 4 days, 16 hours.",
            "usedPercent": 12.534892559051514,
            "resetsAt": "2026-12-13T13:51:53Z",
            "windowMinutes": 10080
           },
           "secondary": {
            "usedPercent": 0,
            "resetsAt": "1970-01-01T00:00:00Z",
            "windowMinutes": 300
           },
           "tertiary": null,
           "extraRateWindows": [
            {
             "id": "antigravity-quota-summary-gemini-5h",
             "window": {
              "resetsAt": "2026-12-09T02:03:35Z",
              "usedPercent": 7.2684526443481445,
              "resetDescription": "You have used some of your 5-hour limit, it will fully refresh in 4 hours, 40 minutes.",
              "windowMinutes": 300
             },
             "title": "Gemini 5-hour"
            },
            {
             "id": "antigravity-quota-summary-gemini-weekly",
             "window": {
              "resetsAt": "2026-12-13T13:51:53Z",
              "usedPercent": 12.534892559051514,
              "resetDescription": "You have used some of your weekly limit, it will fully refresh in 4 days, 16 hours.",
              "windowMinutes": 10080
             },
             "title": "Gemini weekly"
            },
            {
             "id": "antigravity-quota-summary-3p-5h",
             "window": {
              "resetsAt": "1970-01-01T00:00:00Z",
              "usedPercent": 0,
              "windowMinutes": 300
             },
             "title": "Claude/GPT 5-hour"
            },
            {
             "id": "antigravity-quota-summary-3p-weekly",
             "window": {
              "resetsAt": "1970-01-01T00:00:00Z",
              "usedPercent": 0,
              "windowMinutes": 10080
             },
             "title": "Claude/GPT weekly"
            }
           ],
           "updatedAt": "2026-12-08T21:23:31Z",
           "identity": {
            "providerID": "antigravity"
           }
          },
          "rateWindowLabels": {
           "primary": "Gemini Models",
           "secondary": "Claude and GPT"
          }
         }
        ]
        """#

        // 1. Parse fixture with exit code 1 (normal when a provider like Gemini fails).
        guard let parsed = CodexBarUsageService.parseOutput(Data(fixtureJSON.utf8), exitCode: 1) else {
            expect(false, "Expected CodexBar fixture to parse even with exit code 1")
            return
        }
        expect(parsed.exitCode == 1, "Expected preserved exitCode 1, got \(parsed.exitCode)")
        expect(parsed.entriesByProvider.count == 4,
               "Expected 4 supported providers from fixture, got \(parsed.entriesByProvider.count)")

        // Privacy guarantee: accountEmail / identity must never be stored in parsed models.
        let debugDump = String(describing: parsed)
        expect(!debugDump.contains("user@example.com")
               && !debugDump.contains("accountEmail")
               && !debugDump.contains("identity"),
               "Parsed CodexBar model must never retain accountEmail or identity fields")

        // 2. Codex entry
        if let codex = parsed.entriesByProvider[.codex] {
            expect(codex.hasUsage && codex.shortErrorMessage == nil, "Expected Codex usage without error")
            expect(codex.windows.count == 2, "Expected 2 Codex windows, got \(codex.windows.count)")
            let primary = codex.windows.first(where: { $0.slot == .primary })
            let secondary = codex.windows.first(where: { $0.slot == .secondary })
            expect(primary?.displayLabel == "5 saat", "Expected Codex primary label '5 saat'")
            expect(primary?.remainingPercent == 100.0, "Expected Codex primary remaining 100%")
            expect(secondary?.displayLabel == "Haftalık", "Expected Codex secondary label 'Haftalık'")
            expect(secondary?.remainingPercent == 95.0, "Expected Codex secondary remaining 95%")
            expect(secondary?.resetDate == UsageFormatter.parseISO8601("2026-12-11T06:00:10Z"),
                   "Expected Codex secondary reset date parsed")
        } else {
            expect(false, "Expected Codex entry in parsed fixture")
        }

        // 3. Claude entry
        if let claude = parsed.entriesByProvider[.claude] {
            expect(claude.hasUsage && claude.shortErrorMessage == nil, "Expected Claude usage without error")
            let primary = claude.windows.first(where: { $0.slot == .primary })
            let secondary = claude.windows.first(where: { $0.slot == .secondary })
            expect(primary?.displayLabel == "5 saat", "Expected Claude primary label '5 saat'")
            expect(primary?.remainingPercent == 92.0, "Expected Claude primary remaining 92%")
            expect(secondary?.displayLabel == "Haftalık", "Expected Claude secondary label 'Haftalık'")
            expect(secondary?.remainingPercent == 99.0, "Expected Claude secondary remaining 99%")
        } else {
            expect(false, "Expected Claude entry in parsed fixture")
        }

        // 4. Antigravity entry (primary is 10080 weekly, secondary is 300 5-hour -> reversed!)
        if let agy = parsed.entriesByProvider[.antigravity] {
            expect(agy.hasUsage && agy.shortErrorMessage == nil, "Expected Antigravity usage without error")
            let primary = agy.windows.first(where: { $0.slot == .primary })
            let secondary = agy.windows.first(where: { $0.slot == .secondary })
            expect(primary?.windowMinutes == 10_080 && primary?.displayLabel == "Haftalık",
                   "Expected Antigravity primary (10080 min) to be labelled 'Haftalık', got '\(primary?.displayLabel ?? "nil")'")
            expect(secondary?.windowMinutes == 300 && secondary?.displayLabel == "5 saat",
                   "Expected Antigravity secondary (300 min) to be labelled '5 saat', got '\(secondary?.displayLabel ?? "nil")'")
            expect(abs((primary?.remainingPercent ?? 0) - (100.0 - 12.534892559051514)) < 0.001,
                   "Expected Antigravity primary remaining ~87.47%")
            expect(secondary?.remainingPercent == 100.0, "Expected Antigravity secondary remaining 100%")
            expect(secondary?.resetDate == nil, "Expected epoch-1970 resetDate to be nil")
            expect(agy.orderedWindows.map(\.displayLabel) == ["5 saat", "Haftalık"],
                   "Expected orderedWindows to sort 5 saat before Haftalık")
        } else {
            expect(false, "Expected Antigravity entry in parsed fixture")
        }

        // 5. Gemini error entry handling
        if let gemini = parsed.entriesByProvider[.gemini] {
            expect(!gemini.hasUsage, "Expected Gemini error entry to have no usage windows")
            expect(gemini.shortErrorMessage == "Giriş yapılmamış",
                   "Expected Gemini short error 'Giriş yapılmamış', got '\(gemini.shortErrorMessage ?? "nil")'")

            let resolvedGemini: ProviderCardState<NoLocalUsagePayload> = UsageViewModel.resolveProviderState(
                codexBarEntry: gemini,
                localState: nil,
                codexBarAvailable: true,
                codexBarSucceeded: true
            )
            expect(resolvedGemini == .codexBarError(message: "Giriş yapılmamış"),
                   "Expected muted codexBarError state for Gemini")
            expect(resolvedGemini.isMuted, "Expected Gemini error card to be muted")
            expect(resolvedGemini.sourceTag == "CodexBar", "Expected Gemini error card sourceTag 'CodexBar'")
        } else {
            expect(false, "Expected Gemini entry in parsed fixture")
        }

        // 6. Window labelling by minutes & bar level thresholds
        expect(CodexBarUsageService.windowLabel(windowMinutes: 300) == "5 saat", "300 min -> 5 saat")
        expect(CodexBarUsageService.windowLabel(windowMinutes: 10_080) == "Haftalık", "10080 min -> Haftalık")
        expect(CodexBarUsageService.windowLabel(windowMinutes: 1_440) == "1 gün", "1440 min -> 1 gün")
        expect(CodexBarUsageService.windowLabel(windowMinutes: 60) == "1 saat", "60 min -> 1 saat")
        expect(CodexBarUsageService.windowLabel(windowMinutes: 45) == "45 dk", "45 min -> 45 dk")
        expect(
            CodexBarUsageService.windowLabel(windowMinutes: nil, rateWindowLabel: "Session", slot: .primary) == "Session",
            "nil windowMinutes should fall back to rateWindowLabel"
        )
        expect(UsageBarLevel.level(forRemainingPercent: 9.9) == .critical, "< 10% should be critical (red)")
        expect(UsageBarLevel.level(forRemainingPercent: 10.0) == .warning, "10% should be warning (amber)")
        expect(UsageBarLevel.level(forRemainingPercent: 29.9) == .warning, "< 30% should be warning (amber)")
        expect(UsageBarLevel.level(forRemainingPercent: 30.0) == .normal, "30% should be normal")

        // 7. Unknown providers ignored + per-provider fallback resolution
        let extraProvidersJSON = """
        [
          {"provider": "cursor", "source": "api", "usage": {"primary": {"usedPercent": 50, "windowMinutes": 300}}},
          {"provider": "claude", "source": "cli", "error": {"message": "Request timed out"}}
        ]
        """
        if let extraParsed = CodexBarUsageService.parseOutput(Data(extraProvidersJSON.utf8), exitCode: 1) {
            expect(extraParsed.entriesByProvider.count == 1 && extraParsed.entriesByProvider[.claude] != nil,
                   "Expected unknown provider 'cursor' to be ignored")
            expect(extraParsed.entriesByProvider[.claude]?.shortErrorMessage == "Zaman aşımı",
                   "Expected timeout error to map to 'Zaman aşımı'")

            let localClaudeData = ClaudeUsageData(
                last5Hours: ClaudeTokenTotals(inputTokens: 100, outputTokens: 50),
                last7Days: ClaudeTokenTotals(inputTokens: 500, outputTokens: 150),
                scannedFileCount: 1
            )
            let fallbackClaude = UsageViewModel.resolveProviderState(
                codexBarEntry: extraParsed.entriesByProvider[.claude],
                localState: .available(localClaudeData),
                codexBarAvailable: true,
                codexBarSucceeded: true
            )
            expect(fallbackClaude == .local(localClaudeData) && fallbackClaude.sourceTag == "yerel",
                   "Expected Claude to fall back to local data with 'yerel' tag when CodexBar has no usage")
        } else {
            expect(false, "Expected extra providers JSON to parse")
        }

        // 8. End-to-end exit-code-1 CLI execution check (stdout still parsed when exit code == 1)
        let fm = FileManager.default
        let tempScript = fm.temporaryDirectory.appendingPathComponent("serterm-codexbar-mock-\(UUID().uuidString).sh")
        defer { try? fm.removeItem(at: tempScript) }
        do {
            let script = """
            #!/bin/sh
            printf '%s' '[{"provider":"claude","source":"claude","usage":{"primary":{"usedPercent":25,"windowMinutes":300,"resetsAt":"2026-12-09T05:00:00Z"}}},{"provider":"gemini","source":"auto","error":{"message":"Not logged in"}}]'
            exit 1
            """
            try script.write(to: tempScript, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tempScript.path)

            if let fetched = CodexBarUsageService.fetch(cliPath: tempScript.path, timeout: 5.0) {
                expect(fetched.exitCode == 1, "Expected mock CodexBarCLI exitCode 1, got \(fetched.exitCode)")
                expect(fetched.entriesByProvider[.claude]?.windows.first?.remainingPercent == 75.0,
                       "Expected Claude 75% remaining from exit-code-1 CLI stdout")
                expect(fetched.entriesByProvider[.gemini]?.shortErrorMessage == "Giriş yapılmamış",
                       "Expected Gemini error parsed from exit-code-1 CLI stdout")
            } else {
                expect(false, "Expected CodexBarUsageService.fetch to parse stdout on exit code 1")
            }
        } catch {
            expect(false, "Failed to run mock CodexBarCLI exit-code-1 self-test: \(error)")
        }
    }

    private static func testProcessCLIDetection() {
        expect(
            ProcessInspector.detectTool(executableName: "claude", executablePath: "/Users/dev/.local/bin/claude", argv: []) == .claude,
            "Expected direct claude binary detection"
        )
        expect(
            ProcessInspector.detectTool(executableName: "agy", executablePath: "/usr/local/bin/agy", argv: []) == .antigravity,
            "Expected direct agy binary detection"
        )
        expect(
            ProcessInspector.detectTool(executableName: "codex", executablePath: "/opt/homebrew/bin/codex", argv: []) == .codex,
            "Expected direct codex binary detection"
        )
        expect(
            ProcessInspector.detectTool(executableName: "gemini", executablePath: "/opt/homebrew/bin/gemini", argv: []) == .gemini,
            "Expected direct gemini binary detection"
        )
        expect(
            ProcessInspector.detectTool(executableName: "zsh", executablePath: "/bin/zsh", argv: ["-zsh"]) == nil,
            "Expected shell zsh to return nil"
        )
        expect(
            ProcessInspector.detectTool(
                executableName: "node",
                executablePath: "/opt/homebrew/bin/node",
                argv: ["node", "--no-warnings", "/opt/homebrew/lib/node_modules/@openai/codex/bin/codex.js"]
            ) == .codex,
            "Expected node codex script detection via argv"
        )
        expect(
            ProcessInspector.detectTool(
                executableName: "node",
                executablePath: "/opt/homebrew/bin/node",
                argv: ["node", "/usr/local/lib/node_modules/@anthropic-ai/claude-code/cli.js", "--continue"]
            ) == .claude,
            "Expected node claude script detection via argv"
        )
        expect(
            ProcessInspector.detectTool(
                executableName: "node",
                executablePath: "/opt/homebrew/bin/node",
                argv: ["node", "/opt/homebrew/lib/node_modules/@google/gemini-cli/dist/index.js"]
            ) == .gemini,
            "Expected node gemini script detection via argv"
        )
        expect(
            ProcessInspector.detectTool(
                executableName: "node",
                executablePath: "/opt/homebrew/bin/node",
                argv: ["node", "server.js", "--prompt", "ask claude"]
            ) == nil,
            "Expected unrelated node script mentioning claude in user args to return nil"
        )
    }

    private static func testThemesAndFontClamping() {
        let expectedIDs = ["serterm", "solarized", "nord", "tokyo-night"]
        expect(
            Theme.builtIn.map(\.id) == expectedIDs,
            "Expected built-in themes \(expectedIDs), got \(Theme.builtIn.map(\.id))"
        )

        for theme in Theme.builtIn {
            expect(
                theme.light.ansiColors.count == 16,
                "Theme '\(theme.name)' light variant must have exactly 16 ANSI colors, got \(theme.light.ansiColors.count)"
            )
            expect(
                theme.dark.ansiColors.count == 16,
                "Theme '\(theme.name)' dark variant must have exactly 16 ANSI colors, got \(theme.dark.ansiColors.count)"
            )
        }

        expect(
            Theme.theme(id: "nonexistent-theme").id == Theme.serTerm.id,
            "Unknown theme id should fall back to SerTerm"
        )

        // Font size clamping to 9–28
        expect(TerminalFontConfig.clampSize(1) == 9, "Font size 1 should clamp to 9")
        expect(TerminalFontConfig.clampSize(8.9) == 9, "Font size 8.9 should clamp to 9")
        expect(TerminalFontConfig.clampSize(9) == 9, "Font size 9 should remain 9")
        expect(TerminalFontConfig.clampSize(13) == 13, "Font size 13 should remain 13")
        expect(TerminalFontConfig.clampSize(28) == 28, "Font size 28 should remain 28")
        expect(TerminalFontConfig.clampSize(28.5) == 28, "Font size 28.5 should clamp to 28")
        expect(TerminalFontConfig.clampSize(120) == 28, "Font size 120 should clamp to 28")
        expect(TerminalFontConfig.clampSize(.nan) == TerminalFontConfig.defaultSize, "NaN font size should fall back to default 13")
        expect(TerminalFontConfig.clampSize(.infinity) == TerminalFontConfig.defaultSize, "Infinite font size should fall back to default 13")

        // Appearance resolution checks
        expect(AppAppearance.dark.resolvedIsDark(systemColorScheme: .light) == true, "Dark appearance overrides light system scheme")
        expect(AppAppearance.light.resolvedIsDark(systemColorScheme: .dark) == false, "Light appearance overrides dark system scheme")
        expect(AppAppearance.system.resolvedIsDark(systemColorScheme: .dark) == true, "System appearance follows dark scheme")
        expect(AppAppearance.system.resolvedIsDark(systemColorScheme: .light) == false, "System appearance follows light scheme")

        // SettingsStore clamping & UserDefaults persistence
        let suiteName = "com.serhad.serterm.selftest.\(UUID().uuidString)"
        if let testDefaults = UserDefaults(suiteName: suiteName) {
            defer { testDefaults.removePersistentDomain(forName: suiteName) }
            MainActor.assumeIsolated {
                let store = SettingsStore(defaults: testDefaults)
                expect(store.fontSize == TerminalFontConfig.defaultSize, "Default font size should be 13")
                expect(store.fontFamily == TerminalFontConfig.defaultFamily, "Default font family should be SF Mono")
                store.fontSize = 4
                expect(store.fontSize == 9, "SettingsStore should clamp font size below 9 to 9")
                store.fontSize = 99
                expect(store.fontSize == 28, "SettingsStore should clamp font size above 28 to 28")
                store.decreaseFontSize()
                expect(store.fontSize == 27, "decreaseFontSize should decrement by 1")
                store.increaseFontSize()
                expect(store.fontSize == 28, "increaseFontSize should increment by 1")
                store.resetFontSize()
                expect(store.fontSize == 13, "resetFontSize should reset to 13")

                store.themeID = Theme.nord.id
                store.appearance = .dark
                let reloaded = SettingsStore(defaults: testDefaults)
                expect(reloaded.themeID == Theme.nord.id, "Persisted themeID should reload from UserDefaults")
                expect(reloaded.appearance == .dark, "Persisted appearance should reload from UserDefaults")
            }
        }
    }

    private static func testToolLogoLoader() {
        let missingURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("serterm-missing-logo-\(UUID().uuidString).svg")
        expect(
            ToolLogoLoader.loadLogo(at: missingURL) == nil,
            "Logo loader must return nil gracefully for a missing path"
        )

        // Verify expected runtime SVG filenames for all 4 tools.
        let expectedFiles: [(CLITool, String)] = [
            (.claude, "ProviderIcon-claude.svg"),
            (.codex, "ProviderIcon-codex.svg"),
            (.gemini, "ProviderIcon-gemini.svg"),
            (.antigravity, "ProviderIcon-antigravity.svg")
        ]
        for (tool, expectedName) in expectedFiles {
            let url = ToolLogoLoader.svgURL(for: tool)
            expect(
                url.lastPathComponent == expectedName,
                "Expected SVG filename \(expectedName) for \(tool.rawValue), got \(url.lastPathComponent)"
            )
            // If CodexBar is installed on this host, verify the runtime logo loads as a template image.
            if FileManager.default.isReadableFile(atPath: url.path) {
                let image = ToolLogoLoader.logo(for: tool)
                expect(
                    image != nil && image?.isTemplate == true,
                    "Expected runtime CodexBar SVG for \(tool.rawValue) to load with isTemplate == true"
                )
            }
        }
    }

    private static func testV6ProjectsPanel() {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("serterm-v6-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempRoot) }

        // 1. Project type detection on temp dirs
        do {
            let groupDir = tempRoot.appendingPathComponent("yeniprojeler", isDirectory: true)
            let cases: [(String, ProjectKind, (URL) throws -> Void)] = [
                ("proj-swift", .swift, { dir in
                    try "// swift".write(to: dir.appendingPathComponent("Package.swift"), atomically: true, encoding: .utf8)
                }),
                ("proj-node", .node, { dir in
                    try "{}".write(to: dir.appendingPathComponent("package.json"), atomically: true, encoding: .utf8)
                }),
                ("proj-pyproject", .python, { dir in
                    try "[project]".write(to: dir.appendingPathComponent("pyproject.toml"), atomically: true, encoding: .utf8)
                }),
                ("proj-requirements", .python, { dir in
                    try "flask\n".write(to: dir.appendingPathComponent("requirements.txt"), atomically: true, encoding: .utf8)
                }),
                ("proj-go", .go, { dir in
                    try "module example.com/app\n".write(to: dir.appendingPathComponent("go.mod"), atomically: true, encoding: .utf8)
                }),
                ("proj-rust", .rust, { dir in
                    try "[package]\n".write(to: dir.appendingPathComponent("Cargo.toml"), atomically: true, encoding: .utf8)
                }),
                ("proj-xcode", .xcode, { dir in
                    try fm.createDirectory(at: dir.appendingPathComponent("Demo.xcodeproj", isDirectory: true), withIntermediateDirectories: true)
                }),
                ("proj-dockerfile", .docker, { dir in
                    try "FROM alpine\n".write(to: dir.appendingPathComponent("Dockerfile"), atomically: true, encoding: .utf8)
                }),
                ("proj-compose", .docker, { dir in
                    try "services: {}\n".write(to: dir.appendingPathComponent("compose.yaml"), atomically: true, encoding: .utf8)
                }),
                ("proj-plain", .folder, { _ in })
            ]

            for (name, expectedKind, setup) in cases {
                let dir = groupDir.appendingPathComponent(name, isDirectory: true)
                try fm.createDirectory(at: dir, withIntermediateDirectories: true)
                try setup(dir)

                let detected = ProjectScanner.detectProjectKind(in: dir, using: fm)
                expect(
                    detected == expectedKind,
                    "Expected kind \(expectedKind) for \(name), got \(detected)"
                )
            }

            // 2. .git/HEAD parsing (branch + detached + invalid)
            expect(ProjectScanner.parseGitHeadContent("ref: refs/heads/main\n") == "main", "Expected main branch")
            expect(ProjectScanner.parseGitHeadContent("ref: refs/heads/feat/v6-panel\n") == "feat/v6-panel", "Expected slash branch")
            expect(ProjectScanner.parseGitHeadContent("a1b2c3d4e5f6789012345678901234567890abcd\n") == "a1b2c3d", "Expected 7-char short sha for detached HEAD")
            expect(ProjectScanner.parseGitHeadContent("   \n") == nil, "Expected empty HEAD to return nil")
            expect(ProjectScanner.parseGitHeadContent("not-a-valid-sha") == nil, "Expected invalid HEAD to return nil")

            // Filesystem .git/HEAD tests (branch + detached) + branch search + mtime cache
            let swiftDir = groupDir.appendingPathComponent("proj-swift", isDirectory: true)
            let swiftGitDir = swiftDir.appendingPathComponent(".git", isDirectory: true)
            try fm.createDirectory(at: swiftGitDir, withIntermediateDirectories: true)
            try "ref: refs/heads/feature/sidebar-v6\n".write(
                to: swiftGitDir.appendingPathComponent("HEAD"),
                atomically: true,
                encoding: .utf8
            )

            let rustDir = groupDir.appendingPathComponent("proj-rust", isDirectory: true)
            let rustGitDir = rustDir.appendingPathComponent(".git", isDirectory: true)
            try fm.createDirectory(at: rustGitDir, withIntermediateDirectories: true)
            try "deadbeef0123456789abcdef0123456789abcdef\n".write(
                to: rustGitDir.appendingPathComponent("HEAD"),
                atomically: true,
                encoding: .utf8
            )

            let claudeTemp = tempRoot.appendingPathComponent("claude-projects", isDirectory: true)
            try fm.createDirectory(at: claudeTemp, withIntermediateDirectories: true)
            let encodedSwift = Launcher.encodeClaudeProjectPath(swiftDir.standardizedFileURL.path)
            try fm.createDirectory(
                at: claudeTemp.appendingPathComponent(encodedSwift, isDirectory: true),
                withIntermediateDirectories: true
            )

            ProjectScanner.clearMetadataCache()
            let scannedGroups = ProjectScanner.scan(root: tempRoot, claudeProjectsDir: claudeTemp)
            let scannedProjects = scannedGroups.flatMap(\.projects)
            let swiftProject = scannedProjects.first(where: { $0.name == "proj-swift" })
            let rustProject = scannedProjects.first(where: { $0.name == "proj-rust" })

            expect(swiftProject?.kind == .swift, "Expected scanned proj-swift kind .swift")
            expect(swiftProject?.gitBranch == "feature/sidebar-v6", "Expected scanned proj-swift branch 'feature/sidebar-v6', got '\(swiftProject?.gitBranch ?? "nil")'")
            expect(swiftProject?.hasClaudeSession == true, "Expected scanned proj-swift hasClaudeSession == true")
            expect(rustProject?.kind == .rust, "Expected scanned proj-rust kind .rust")
            expect(rustProject?.gitBranch == "deadbee", "Expected detached short SHA 'deadbee', got '\(rustProject?.gitBranch ?? "nil")'")
            expect(rustProject?.hasClaudeSession == false, "Expected scanned proj-rust hasClaudeSession == false")
            expect(ProjectScanner.cachedMetadataCount() >= cases.count, "Expected metadata cache populated after scan")

            // Branch name search matching
            let branchMatches = ProjectScanner.filter(groups: scannedGroups, query: "sidebar-v6")
            expect(
                branchMatches.flatMap(\.projects).map(\.name) == ["proj-swift"],
                "Expected search query to match git branch name"
            )

            // Open-in-tab path matching
            let openDirs: Set<String> = [swiftDir.standardizedFileURL.appendingPathComponent("Sources").path]
            expect(
                ProjectScanner.isProjectOpen(swiftDir.standardizedFileURL.path, openTabDirectories: openDirs),
                "Expected open subdirectory tab to mark project as open"
            )
            expect(
                !ProjectScanner.isProjectOpen(rustDir.standardizedFileURL.path, openTabDirectories: openDirs),
                "Expected unrelated project not to be marked open"
            )
        } catch {
            expect(false, "Failed v6 project scanner self-test: \(error)")
        }

        // 3. Turkish-safe group header (normal case, never ASCII-uppercased)
        let headerYeni = ProjectScanner.displayGroupHeader(for: "yeniprojeler")
        expect(headerYeni == "yeniprojeler" && !headerYeni.contains("YENIPROJELER"),
               "Expected normal-case Turkish-safe header 'yeniprojeler', got '\(headerYeni)'")
        let headerIsler = ProjectScanner.displayGroupHeader(for: "işler")
        expect(headerIsler == "işler" && !headerIsler.contains("I"),
               "Expected Turkish 'işler' header preserved without ASCII 'I', got '\(headerIsler)'")

        // 4. Pin persistence round-trip, collapse defaults/persistence, sidebar width clamping/persistence
        let suiteName = "com.serhad.serterm.v6.selftest.\(UUID().uuidString)"
        if let testDefaults = UserDefaults(suiteName: suiteName) {
            defer { testDefaults.removePersistentDomain(forName: suiteName) }
            MainActor.assumeIsolated {
                let vm1 = ProjectsViewModel(rootURL: tempRoot, defaults: testDefaults, autoRefresh: false)
                expect(vm1.pinnedPaths.isEmpty, "Expected empty pins initially")
                expect(vm1.sidebarWidth == SidebarLayoutConfig.defaultWidth, "Expected default sidebar width 280")

                let pathA = "/Users/dev/Projeler/yeniprojeler/serterm"
                let pathB = "/Users/dev/Projeler/işler/demo"
                vm1.togglePin(path: pathA)
                vm1.togglePin(path: pathB)
                expect(vm1.isPinned(path: pathA) && vm1.isPinned(path: pathB), "Expected both paths pinned")

                // Default collapse rule: > 12 projects collapsed except first group (index 0)
                expect(!vm1.isGroupCollapsed(groupID: "first", index: 0, projectCount: 25),
                       "First group must start expanded even with > 12 projects")
                expect(vm1.isGroupCollapsed(groupID: "second", index: 1, projectCount: 13),
                       "Second group with > 12 projects must start collapsed")
                expect(!vm1.isGroupCollapsed(groupID: "third", index: 2, projectCount: 12),
                       "Group with <= 12 projects must start expanded")

                // Toggle second group open and first group closed
                vm1.toggleGroupCollapsed(groupID: "second", index: 1, projectCount: 13)
                vm1.toggleGroupCollapsed(groupID: "first", index: 0, projectCount: 25)

                // Sidebar width clamping
                vm1.sidebarWidth = 100
                expect(vm1.sidebarWidth == 240, "Sidebar width below 240 must clamp to 240")
                vm1.sidebarWidth = 900
                expect(vm1.sidebarWidth == 420, "Sidebar width above 420 must clamp to 420")
                vm1.sidebarWidth = 336

                // Reload fresh viewModel from same UserDefaults and verify round-trip
                let vm2 = ProjectsViewModel(rootURL: tempRoot, defaults: testDefaults, autoRefresh: false)
                expect(vm2.pinnedPaths == [pathA, pathB], "Pinned paths must persist across reload, got \(vm2.pinnedPaths)")
                expect(!vm2.isGroupCollapsed(groupID: "second", index: 1, projectCount: 13),
                       "Expanded override for second group must persist")
                expect(vm2.isGroupCollapsed(groupID: "first", index: 0, projectCount: 25),
                       "Collapsed override for first group must persist")
                expect(vm2.sidebarWidth == 336, "Persisted sidebar width 336 must reload, got \(vm2.sidebarWidth)")

                // Unpin round-trip
                vm2.togglePin(path: pathA)
                let vm3 = ProjectsViewModel(rootURL: tempRoot, defaults: testDefaults, autoRefresh: false)
                expect(vm3.pinnedPaths == [pathB] && !vm3.isPinned(path: pathA),
                       "Unpinned path must stay removed after reload")

                // "Proje oluştur": an empty folder outside the scan root is pinned and listed.
                let outside = fm.temporaryDirectory.appendingPathComponent("umay-new-\(UUID().uuidString)", isDirectory: true)
                try? fm.createDirectory(at: outside, withIntermediateDirectories: true)
                defer { try? fm.removeItem(at: outside) }
                let added = vm3.addProject(at: outside)
                expect(added != nil, "addProject must accept an existing empty folder")
                expect(vm3.pinnedProjects.contains { $0.path == added?.path },
                       "Added folder must appear in the pinned list, got \(vm3.pinnedProjects.map(\.path))")
                expect(vm3.addProject(at: outside.appendingPathComponent("missing")) == nil,
                       "addProject must reject a missing folder")
            }
        }
    }
}
