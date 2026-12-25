import AppKit
import SwiftUI

// MARK: - Sidebar Layout & Persistence Helpers

enum SidebarLayoutConfig {
    static let minWidth: Double = 240
    static let maxWidth: Double = 420
    static let defaultWidth: Double = 280
    static let collapseThreshold: Int = 12

    static func clampWidth(_ value: Double) -> Double {
        guard value.isFinite else { return defaultWidth }
        return min(maxWidth, max(minWidth, value.rounded()))
    }
}

struct VisibleProjectRow: Identifiable, Equatable {
    let id: String
    let project: Project
    let isPinnedSection: Bool

    static func pinnedID(for project: Project) -> String {
        "pinned::\(project.id)"
    }

    static func groupID(group: ProjectGroup, project: Project) -> String {
        "group::\(group.id)::\(project.id)"
    }
}

// MARK: - View Model

@MainActor
final class ProjectsViewModel: ObservableObject {
    enum PersistenceKeys {
        static let pinnedPaths = "serterm.pinnedProjects"
        static let collapsedGroups = "serterm.collapsedGroups"
        static let sidebarWidth = "serterm.sidebarWidth"
        static let pinnedSectionKey = "__serterm_pinned__"
        static let lastOpened = "serterm.lastOpened"
        static let projectColors = "serterm.projectColors"
    }

    @Published var groups: [ProjectGroup] = []
    @Published var searchQuery: String = ""
    @Published var selectedRowID: String?
    @Published var isLoading: Bool = false
    @Published var pinnedPaths: [String]
    /// When each project was last opened in UmayWorks (shown on the dashboard).
    @Published private(set) var lastOpened: [String: Date] = [:]
    /// User-chosen card color per project (`ProjectColor` raw value).
    @Published private(set) var projectColors: [String: String] = [:]
    /// Pinned folders the scanner does not list (outside ~/Projeler, or still empty).
    @Published var unscannedPinned: [String: Project] = [:]
    @Published var collapsedGroupOverrides: [String: Bool]
    @Published var sidebarWidth: Double {
        didSet {
            let clamped = SidebarLayoutConfig.clampWidth(sidebarWidth)
            if clamped != sidebarWidth {
                sidebarWidth = clamped
                return
            }
            defaults.set(clamped, forKey: PersistenceKeys.sidebarWidth)
        }
    }
    @Published var isVSCodeAvailable: Bool = false
    @Published var inlineNotice: String?

    let rootURL: URL
    private let defaults: UserDefaults
    private var vsCodeBinaryPath: String?
    private var vsCodeAppURL: URL?
    private var noticeDismissTask: Task<Void, Never>?

    init(
        rootURL: URL = ProjectScanner.defaultRootURL(),
        defaults: UserDefaults = .standard,
        autoRefresh: Bool = true
    ) {
        self.rootURL = rootURL
        self.defaults = defaults

        let storedPins = defaults.stringArray(forKey: PersistenceKeys.pinnedPaths) ?? []
        var uniquePins: [String] = []
        var seenPins = Set<String>()
        for rawPath in storedPins {
            let normalized = Self.normalizePath(rawPath)
            if !normalized.isEmpty && seenPins.insert(normalized).inserted {
                uniquePins.append(normalized)
            }
        }
        self.pinnedPaths = uniquePins
        let storedOpened = defaults.dictionary(forKey: PersistenceKeys.lastOpened) as? [String: Double] ?? [:]
        self.lastOpened = storedOpened.mapValues { Date(timeIntervalSince1970: $0) }
        self.projectColors = defaults.dictionary(forKey: PersistenceKeys.projectColors) as? [String: String] ?? [:]

        if let storedCollapsed = defaults.dictionary(forKey: PersistenceKeys.collapsedGroups) as? [String: Bool] {
            self.collapsedGroupOverrides = storedCollapsed
        } else {
            self.collapsedGroupOverrides = [:]
        }

        if defaults.object(forKey: PersistenceKeys.sidebarWidth) != nil {
            self.sidebarWidth = SidebarLayoutConfig.clampWidth(
                defaults.double(forKey: PersistenceKeys.sidebarWidth)
            )
        } else {
            self.sidebarWidth = SidebarLayoutConfig.defaultWidth
        }

        if autoRefresh {
            refresh()
        }
    }

    var isSearching: Bool {
        !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var allProjectsByPath: [String: Project] {
        var map: [String: Project] = [:]
        for group in groups {
            for project in group.projects {
                map[Self.normalizePath(project.path)] = project
            }
        }
        return map
    }

    var pinnedProjects: [Project] {
        let lookup = allProjectsByPath.merging(unscannedPinned) { scanned, _ in scanned }
        let query = searchQuery
        return pinnedPaths.compactMap { path in
            guard let project = lookup[path] else { return nil }
            guard ProjectScanner.matchesQuery(project, query: query) else { return nil }
            return project
        }
    }

    var filteredGroups: [ProjectGroup] {
        let base = ProjectScanner.filter(groups: groups, query: searchQuery)
        guard isSearching else { return base }

        // Avoid duplicating pinned matches in regular groups while searching.
        let pinnedSet = Set(pinnedPaths)
        return base.compactMap { group in
            let remaining = group.projects.filter { !pinnedSet.contains(Self.normalizePath($0.path)) }
            guard !remaining.isEmpty else { return nil }
            let latest = remaining.map(\.modifiedAt).max() ?? group.latestModified
            return ProjectGroup(
                id: group.id,
                parentName: group.parentName,
                projects: remaining,
                latestModified: latest
            )
        }
    }

    var totalProjectCount: Int {
        groups.reduce(0) { $0 + $1.projects.count }
    }

    var isPinnedSectionCollapsed: Bool {
        if isSearching { return false }
        return collapsedGroupOverrides[PersistenceKeys.pinnedSectionKey] ?? false
    }

    func togglePinnedSectionCollapsed() {
        let next = !isPinnedSectionCollapsed
        collapsedGroupOverrides[PersistenceKeys.pinnedSectionKey] = next
        persistCollapsedGroups()
    }

    /// Returns whether a group is currently collapsed.
    /// Groups with > 12 projects start collapsed except the first group (index 0).
    func isGroupCollapsed(groupID: String, index: Int, projectCount: Int) -> Bool {
        if isSearching { return false }
        if let explicit = collapsedGroupOverrides[groupID] {
            return explicit
        }
        return index > 0 && projectCount > SidebarLayoutConfig.collapseThreshold
    }

    func toggleGroupCollapsed(groupID: String, index: Int, projectCount: Int) {
        let current = isGroupCollapsed(groupID: groupID, index: index, projectCount: projectCount)
        collapsedGroupOverrides[groupID] = !current
        persistCollapsedGroups()
    }

    func isPinned(_ project: Project) -> Bool {
        isPinned(path: project.path)
    }

    func isPinned(path: String) -> Bool {
        let normalized = Self.normalizePath(path)
        return pinnedPaths.contains(normalized)
    }

    func togglePin(for project: Project) {
        togglePin(path: project.path)
    }

    func togglePin(path: String) {
        let normalized = Self.normalizePath(path)
        if let index = pinnedPaths.firstIndex(of: normalized) {
            pinnedPaths.remove(at: index)
        } else {
            pinnedPaths.append(normalized)
        }
        defaults.set(pinnedPaths, forKey: PersistenceKeys.pinnedPaths)
    }

    func color(for project: Project) -> ProjectColor? {
        projectColors[Self.normalizePath(project.path)].flatMap(ProjectColor.init(rawValue:))
    }

    func setColor(_ color: ProjectColor?, for project: Project) {
        projectColors[Self.normalizePath(project.path)] = color?.rawValue
        defaults.set(projectColors, forKey: PersistenceKeys.projectColors)
    }

    func markOpened(_ project: Project) {
        lastOpened[Self.normalizePath(project.path)] = Date()
        defaults.set(lastOpened.mapValues(\.timeIntervalSince1970), forKey: PersistenceKeys.lastOpened)
    }

    /// Adds a folder as a pinned project so it stays in the list; returns it for opening.
    func addProject(at url: URL) -> Project? {
        guard let project = ProjectScanner.project(at: url) else { return nil }
        let path = Self.normalizePath(project.path)
        if !isPinned(path: path) { togglePin(path: path) }
        if allProjectsByPath[path] == nil { unscannedPinned[path] = project }
        return project
    }

    func resetSidebarWidth() {
        sidebarWidth = SidebarLayoutConfig.defaultWidth
    }

    var visibleRows: [VisibleProjectRow] {
        var rows: [VisibleProjectRow] = []

        let pinned = pinnedProjects
        if !pinned.isEmpty && !isPinnedSectionCollapsed {
            for project in pinned {
                rows.append(
                    VisibleProjectRow(
                        id: VisibleProjectRow.pinnedID(for: project),
                        project: project,
                        isPinnedSection: true
                    )
                )
            }
        }

        let displayGroups = filteredGroups
        for (index, group) in displayGroups.enumerated() {
            guard !isGroupCollapsed(groupID: group.id, index: index, projectCount: group.projects.count) else {
                continue
            }
            for project in group.projects {
                rows.append(
                    VisibleProjectRow(
                        id: VisibleProjectRow.groupID(group: group, project: project),
                        project: project,
                        isPinnedSection: false
                    )
                )
            }
        }

        return rows
    }

    var selectedProject: Project? {
        guard let selectedRowID else { return nil }
        return visibleRows.first(where: { $0.id == selectedRowID })?.project
    }

    func moveSelection(delta: Int) {
        let rows = visibleRows
        guard !rows.isEmpty else {
            selectedRowID = nil
            return
        }
        guard let currentID = selectedRowID,
              let index = rows.firstIndex(where: { $0.id == currentID }) else {
            selectedRowID = delta >= 0 ? rows.first?.id : rows.last?.id
            return
        }
        let nextIndex = max(0, min(rows.count - 1, index + delta))
        selectedRowID = rows[nextIndex].id
    }

    func refresh(invalidatePathCache: Bool = false) {
        if invalidatePathCache {
            Launcher.invalidatePathCache()
        }
        isLoading = true
        let targetRoot = rootURL
        let pins = pinnedPaths
        Task.detached(priority: .userInitiated) {
            let scanned = ProjectScanner.scan(root: targetRoot)
            let scannedPaths = Set(scanned.flatMap { $0.projects.map { Self.normalizePath($0.path) } })
            var extras: [String: Project] = [:]
            for path in pins where !scannedPaths.contains(path) {
                extras[path] = ProjectScanner.project(at: URL(fileURLWithPath: path, isDirectory: true))
            }
            let unscanned = extras
            let vsCode = Launcher.resolveVSCode()
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.groups = scanned
                self.unscannedPinned = unscanned
                self.vsCodeBinaryPath = vsCode.binaryPath
                self.vsCodeAppURL = vsCode.appURL
                self.isVSCodeAvailable = (vsCode.binaryPath != nil || vsCode.appURL != nil)
                self.isLoading = false
                if let current = self.selectedRowID,
                   !self.visibleRows.contains(where: { $0.id == current }) {
                    self.selectedRowID = nil
                }
            }
        }
    }

    func launchToolDirectly(
        project: Project,
        kind: SessionKind,
        mode: LaunchMode,
        onLaunchTool: @escaping (Project, SessionKind, String, LaunchMode) -> Void
    ) {
        guard let binaryName = kind.binaryName else { return }
        let projectPath = project.path
        let checkPriorClaude = (kind == .claude && mode == .continueSession)

        Task.detached(priority: .userInitiated) {
            let binary = Launcher.resolveBinary(binaryName)
            let hasPrior = checkPriorClaude ? Launcher.hasPriorClaudeSession(for: projectPath) : true
            await MainActor.run { [weak self] in
                guard let self else { return }
                guard let binary else {
                    self.showInlineNotice("`\(binaryName)` bulunamadı. Login shell PATH veya ~/.local/bin/\(binaryName) konumunu kontrol edin.")
                    return
                }
                if checkPriorClaude && !hasPrior {
                    self.showInlineNotice("'\(project.name)' için önceki Claude oturumu bulunamadı.")
                    return
                }
                self.inlineNotice = nil
                onLaunchTool(project, kind, binary, mode)
            }
        }
    }

    func openInVSCode(project: Project) {
        if let appURL = vsCodeAppURL, FileManager.default.fileExists(atPath: appURL.path) {
            let config = NSWorkspace.OpenConfiguration()
            NSWorkspace.shared.open([project.url], withApplicationAt: appURL, configuration: config)
            return
        }

        if let binaryPath = vsCodeBinaryPath {
            let projectPath = project.path
            Task.detached(priority: .userInitiated) {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: binaryPath)
                process.arguments = [projectPath]
                process.environment = Launcher.processEnvironmentDictionary()
                process.standardOutput = FileHandle.nullDevice
                process.standardError = FileHandle.nullDevice
                process.standardInput = FileHandle.nullDevice
                try? process.run()
            }
        }
    }

    func revealInFinder(project: Project) {
        NSWorkspace.shared.activateFileViewerSelecting([project.url])
    }

    func copyPath(project: Project) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(project.path, forType: .string)
    }

    func showInlineNotice(_ message: String) {
        noticeDismissTask?.cancel()
        withAnimation(.easeOut(duration: 0.15)) {
            inlineNotice = message
        }
        noticeDismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            await MainActor.run {
                withAnimation(.easeOut(duration: 0.2)) {
                    self?.inlineNotice = nil
                }
            }
        }
    }

    private func persistCollapsedGroups() {
        defaults.set(collapsedGroupOverrides, forKey: PersistenceKeys.collapsedGroups)
    }

    nonisolated private static func normalizePath(_ path: String) -> String {
        var normalized = URL(fileURLWithPath: path).standardizedFileURL.path
        while normalized.count > 1 && normalized.hasSuffix("/") {
            normalized.removeLast()
        }
        return normalized
    }
}

// MARK: - Sidebar View

struct ProjectsSidebar: View {
    @ObservedObject var viewModel: ProjectsViewModel
    @ObservedObject var usageViewModel: UsageViewModel
    @Binding var isSearchFocused: Bool
    var openTabDirectories: Set<String> = []
    var accentColor: Color = .accentColor
    let onLaunchTerminal: (Project) -> Void
    let onLaunchTool: (Project, SessionKind, String, LaunchMode) -> Void
    let onReturnFocusToTerminal: () -> Void
    var onOpenRemote: ((RemoteTarget) -> Void)? = nil
    /// `host|folder` of open remote tabs, and of the selected tab.
    var openRemoteKeys: Set<String> = []
    var selectedRemoteKey: String? = nil

    @AppStorage("serterm.sidebarHost") private var selectedHost = ""
    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var searchFieldFocused: Bool
    @FocusState private var listFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            UsagePanelView(viewModel: usageViewModel)

            Divider()
                .opacity(colorScheme == .dark ? 0.35 : 0.6)

            if let onOpenRemote {
                SidebarHostTabs(selection: $selectedHost, accentColor: accentColor)
                Divider()
                    .opacity(colorScheme == .dark ? 0.35 : 0.6)
                if !selectedHost.isEmpty {
                    SidebarRemoteProjects(host: selectedHost, openKeys: openRemoteKeys, selectedKey: selectedRemoteKey,
                                          accentColor: accentColor, onOpen: onOpenRemote)
                } else {
                    localProjects
                }
            } else {
                localProjects
            }
        }
        .background(.ultraThinMaterial)
        .onChange(of: searchFieldFocused) { _, focused in
            isSearchFocused = focused
        }
        .onChange(of: isSearchFocused) { _, focused in
            if searchFieldFocused != focused {
                searchFieldFocused = focused
            }
        }
    }

    @ViewBuilder
    private var localProjects: some View {
            headerSection
                .padding(.horizontal, 12)
                .padding(.top, 10)
                .padding(.bottom, 8)

            searchField
                .padding(.horizontal, 12)
                .padding(.bottom, 8)

            if let notice = viewModel.inlineNotice {
                inlineNoticeBanner(notice)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }

            Divider()
                .opacity(colorScheme == .dark ? 0.35 : 0.6)

            contentArea
    }

    private var headerSection: some View {
        HStack(spacing: 8) {
            Text("Projeler")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary)

            if viewModel.totalProjectCount > 0 {
                Text("\(viewModel.totalProjectCount)")
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        Capsule()
                            .fill(Color.primary.opacity(colorScheme == .dark ? 0.09 : 0.07))
                    )
            }

            Spacer()

            Button {
                chooseProjectFolder()
            } label: {
                Image(systemName: "folder.badge.plus")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(SubtleIconButtonStyle())
            .help("Proje oluştur veya klasör aç")
            .accessibilityLabel("Proje oluştur")

            Button {
                viewModel.refresh(invalidatePathCache: true)
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(SubtleIconButtonStyle())
            .help("Projeleri yenile")
            .accessibilityLabel("Projeleri yenile")
        }
    }

    private func chooseProjectFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = viewModel.rootURL
        panel.message = "Proje klasörünü seçin ya da \"Yeni Klasör\" ile oluşturun"
        panel.prompt = "Projeyi Aç"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let project = viewModel.addProject(at: url) else {
            viewModel.showInlineNotice("Klasör açılamadı: \(url.path)")
            return
        }
        askToolAndLaunch(project)
    }

    /// New project: ask Claude or Antigravity, then continue the folder's last conversation if it has one.
    private func askToolAndLaunch(_ project: Project) {
        let disabled = UserDefaults.standard.string(forKey: AIToolSettings.key) ?? ""
        let kinds: [SessionKind] = [.claude, .antigravity].filter {
            AIToolSettings.isEnabled($0 == .claude ? .claude : .antigravity, disabled: disabled)
        }
        guard !kinds.isEmpty else {
            onLaunchTerminal(project)
            return
        }
        let alert = NSAlert()
        alert.messageText = "'\(project.name)' nasıl açılsın?"
        alert.informativeText = "Klasörde önceki bir konuşma varsa kaldığı yerden devam edilir, yoksa yeni oturum başlar."
        kinds.forEach { alert.addButton(withTitle: $0.displayName) }
        alert.addButton(withTitle: "İptal")
        let launch: (NSApplication.ModalResponse) -> Void = { response in
            let index = response.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
            guard index >= 0, index < kinds.count else { return }
            let kind = kinds[index]
            let hasHistory = kind == .claude
                ? Launcher.hasPriorClaudeSession(for: project.path)
                : Launcher.hasPriorAntigravitySession(for: project.path)
            viewModel.launchToolDirectly(
                project: project,
                kind: kind,
                mode: hasHistory ? .continueSession : .newSession,
                onLaunchTool: onLaunchTool
            )
        }
        if let window = NSApp.keyWindow ?? NSApp.mainWindow {
            alert.beginSheetModal(for: window, completionHandler: launch)
        } else {
            launch(alert.runModal())
        }
    }

    private func inlineNoticeBanner(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 10.5))
                .foregroundStyle(.orange)
                .padding(.top, 1)

            Text(message)
                .font(.system(size: 11))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 2)

            Button {
                withAnimation(.easeOut(duration: 0.15)) {
                    viewModel.inlineNotice = nil
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 16, height: 16)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Uyarıyı kapat")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color.orange.opacity(colorScheme == .dark ? 0.16 : 0.12))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(Color.orange.opacity(0.28), lineWidth: 0.75)
        )
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.tertiary)

            TextField("Proje veya dal ara...", text: $viewModel.searchQuery)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .focused($searchFieldFocused)
                .accessibilityLabel("Projelerde veya git dallarında ara")
                .onSubmit {
                    if let target = viewModel.selectedProject ?? viewModel.visibleRows.first?.project {
                        onLaunchTerminal(target)
                    }
                }
                .onKeyPress(.upArrow) {
                    viewModel.moveSelection(delta: -1)
                    listFocused = true
                    return .handled
                }
                .onKeyPress(.downArrow) {
                    viewModel.moveSelection(delta: 1)
                    listFocused = true
                    return .handled
                }
                .onKeyPress(.return, phases: .down) { keyPress in
                    guard keyPress.modifiers.contains(.command) || keyPress.modifiers.contains(.option),
                          let target = viewModel.selectedProject ?? viewModel.visibleRows.first?.project else {
                        return .ignored
                    }
                    return handleReturnKey(keyPress: keyPress, project: target)
                }
                .onKeyPress(.escape) {
                    if !viewModel.searchQuery.isEmpty {
                        viewModel.searchQuery = ""
                    } else {
                        searchFieldFocused = false
                        onReturnFocusToTerminal()
                    }
                    return .handled
                }

            if !viewModel.searchQuery.isEmpty {
                Button {
                    viewModel.searchQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .help("Aramayı temizle")
                .accessibilityLabel("Aramayı temizle")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color.primary.opacity(colorScheme == .dark ? 0.07 : 0.055))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(
                    searchFieldFocused
                        ? accentColor.opacity(0.65)
                        : Color.primary.opacity(colorScheme == .dark ? 0.1 : 0.08),
                    lineWidth: 1
                )
        )
    }

    @ViewBuilder
    private var contentArea: some View {
        let pinned = viewModel.pinnedProjects
        let filtered = viewModel.filteredGroups

        if pinned.isEmpty && filtered.isEmpty {
            VStack(spacing: 8) {
                Spacer()
                Image(systemName: viewModel.searchQuery.isEmpty ? "folder.badge.questionmark" : "magnifyingglass")
                    .font(.system(size: 24, weight: .light))
                    .foregroundStyle(.tertiary)
                Text(viewModel.searchQuery.isEmpty ? "Proje bulunamadı" : "Eşleşen proje yok")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                if viewModel.searchQuery.isEmpty {
                    Text(viewModel.rootURL.path.replacingOccurrences(
                        of: FileManager.userHome.path,
                        with: "~"
                    ))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
                }
                Spacer()
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: true) {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        if !pinned.isEmpty {
                            pinnedSection(pinned)
                        }

                        ForEach(Array(filtered.enumerated()), id: \.element.id) { index, group in
                            groupSection(group: group, index: index)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 10)
                }
                .focusable()
                .focusEffectDisabled()
                .focused($listFocused)
                .onKeyPress(.upArrow) {
                    viewModel.moveSelection(delta: -1)
                    if let id = viewModel.selectedRowID {
                        withAnimation(.easeOut(duration: 0.12)) {
                            proxy.scrollTo(id, anchor: .center)
                        }
                    }
                    return .handled
                }
                .onKeyPress(.downArrow) {
                    viewModel.moveSelection(delta: 1)
                    if let id = viewModel.selectedRowID {
                        withAnimation(.easeOut(duration: 0.12)) {
                            proxy.scrollTo(id, anchor: .center)
                        }
                    }
                    return .handled
                }
                .onKeyPress(.return, phases: .down) { keyPress in
                    guard let selected = viewModel.selectedProject else {
                        return .ignored
                    }
                    return handleReturnKey(keyPress: keyPress, project: selected)
                }
                .onKeyPress(.escape) {
                    listFocused = false
                    onReturnFocusToTerminal()
                    return .handled
                }
            }
        }
    }

    private func handleReturnKey(keyPress: KeyPress, project: Project) -> KeyPress.Result {
        if keyPress.modifiers.contains(.command) {
            viewModel.launchToolDirectly(
                project: project,
                kind: .claude,
                mode: .continueSession,
                onLaunchTool: onLaunchTool
            )
            return .handled
        }
        if keyPress.modifiers.contains(.option) {
            viewModel.launchToolDirectly(
                project: project,
                kind: .antigravity,
                mode: .continueSession,
                onLaunchTool: onLaunchTool
            )
            return .handled
        }
        if keyPress.modifiers.isEmpty {
            onLaunchTerminal(project)
            return .handled
        }
        return .ignored
    }

    private func pinnedSection(_ projects: [Project]) -> some View {
        let collapsed = viewModel.isPinnedSectionCollapsed
        return VStack(alignment: .leading, spacing: 3) {
            CollapsibleSectionHeader(
                title: "Sabitlenenler",
                count: projects.count,
                isCollapsed: collapsed,
                leadingIcon: "pin.fill",
                leadingIconColor: accentColor
            ) {
                withAnimation(.easeOut(duration: 0.15)) {
                    viewModel.togglePinnedSectionCollapsed()
                }
            }

            if !collapsed {
                VStack(spacing: 2) {
                    ForEach(projects) { project in
                        let rowID = VisibleProjectRow.pinnedID(for: project)
                        makeRow(project: project, rowID: rowID)
                    }
                }
            }
        }
    }

    private func groupSection(group: ProjectGroup, index: Int) -> some View {
        let collapsed = viewModel.isGroupCollapsed(
            groupID: group.id,
            index: index,
            projectCount: group.projects.count
        )
        return VStack(alignment: .leading, spacing: 3) {
            CollapsibleSectionHeader(
                title: ProjectScanner.displayGroupHeader(for: group.parentName),
                count: group.projects.count,
                isCollapsed: collapsed
            ) {
                withAnimation(.easeOut(duration: 0.15)) {
                    viewModel.toggleGroupCollapsed(
                        groupID: group.id,
                        index: index,
                        projectCount: group.projects.count
                    )
                }
            }

            if !collapsed {
                VStack(spacing: 2) {
                    ForEach(group.projects) { project in
                        let rowID = VisibleProjectRow.groupID(group: group, project: project)
                        makeRow(project: project, rowID: rowID)
                    }
                }
            }
        }
    }

    private func makeRow(project: Project, rowID: String) -> some View {
        let isOpen = ProjectScanner.isProjectOpen(project.path, openTabDirectories: openTabDirectories)
        let isPinned = viewModel.isPinned(project)

        return ProjectRowView(
            project: project,
            isSelected: viewModel.selectedRowID == rowID,
            isOpenInTab: isOpen,
            isPinned: isPinned,
            isVSCodeAvailable: viewModel.isVSCodeAvailable,
            accentColor: accentColor,
            onSelect: {
                viewModel.selectedRowID = rowID
                listFocused = true
            },
            onLaunchTerminal: {
                viewModel.selectedRowID = rowID
                onLaunchTerminal(project)
            },
            onLaunchTool: { kind, binaryPath, mode in
                viewModel.selectedRowID = rowID
                onLaunchTool(project, kind, binaryPath, mode)
            },
            onLaunchToolDirect: { kind, mode in
                viewModel.selectedRowID = rowID
                viewModel.launchToolDirectly(
                    project: project,
                    kind: kind,
                    mode: mode,
                    onLaunchTool: onLaunchTool
                )
            },
            onTogglePin: {
                withAnimation(.easeOut(duration: 0.15)) {
                    viewModel.togglePin(for: project)
                }
            },
            onRevealInFinder: {
                viewModel.revealInFinder(project: project)
            },
            onOpenInVSCode: {
                viewModel.openInVSCode(project: project)
            },
            onCopyPath: {
                viewModel.copyPath(project: project)
            }
        )
        .id(rowID)
    }
}

// MARK: - Collapsible Group Header

private struct CollapsibleSectionHeader: View {
    let title: String
    let count: Int
    let isCollapsed: Bool
    var leadingIcon: String? = nil
    var leadingIconColor: Color = .secondary
    let onToggle: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @ViewState private var isHovered: Bool = false

    var body: some View {
        Button(action: onToggle) {
            HStack(spacing: 5) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(isCollapsed ? 0 : 90))
                    .frame(width: 10, height: 10)

                if let leadingIcon {
                    Image(systemName: leadingIcon)
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(leadingIconColor.opacity(0.85))
                }

                Text(title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 4)

                Text("\(count)")
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isHovered ? Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.045) : Color.clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.1)) {
                isHovered = hovering
            }
        }
        .accessibilityLabel("\(title), \(count) proje, \(isCollapsed ? "kapalı" : "açık")")
    }
}

// MARK: - Project Row

private struct ProjectRowView: View {
    let project: Project
    let isSelected: Bool
    let isOpenInTab: Bool
    let isPinned: Bool
    let isVSCodeAvailable: Bool
    let accentColor: Color
    let onSelect: () -> Void
    let onLaunchTerminal: () -> Void
    let onLaunchTool: (SessionKind, String, LaunchMode) -> Void
    let onLaunchToolDirect: (SessionKind, LaunchMode) -> Void
    @AppStorage(AIToolSettings.key) private var disabledTools = ""
    private var claudeOn: Bool { AIToolSettings.isEnabled(.claude, disabled: disabledTools) }
    private var agyOn: Bool { AIToolSettings.isEnabled(.antigravity, disabled: disabledTools) }
    let onTogglePin: () -> Void
    let onRevealInFinder: () -> Void
    let onOpenInVSCode: () -> Void
    let onCopyPath: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @ViewState private var isHovered: Bool = false
    @ViewState private var showClaudePopover: Bool = false
    @ViewState private var showAntigravityPopover: Bool = false

    private var showHoverActions: Bool {
        isHovered || showClaudePopover || showAntigravityPopover
    }

    var body: some View {
        HStack(spacing: 8) {
            projectKindTile

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    if isOpenInTab {
                        Circle()
                            .fill(accentColor)
                            .frame(width: 6, height: 6)
                            .help("Açık sekmesi var")
                    }

                    Text(project.name)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    if let branch = project.gitBranch, !showHoverActions {
                        gitBranchChip(branch)
                    }
                }

                Text(ProjectScanner.relativeModifiedString(for: project.modifiedAt))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(minWidth: 0, alignment: .leading)

            Spacer(minLength: 4)

            if showHoverActions {
                actionButtons
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
            } else if !project.resumableTools.isEmpty {
                resumableToolLogos
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(minHeight: 42)
        .background(rowBackground)
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) {
                isHovered = hovering
            }
        }
        .onTapGesture(count: 2) {
            // Double-click: Claude (or Antigravity if Claude is off), continuing the last conversation.
            switch AIToolSettings.preferredLaunchKind(disabled: disabledTools) {
            case .claude?: onLaunchToolDirect(.claude, project.hasClaudeSession ? .continueSession : .newSession)
            case .antigravity?:
                onLaunchToolDirect(.antigravity, Launcher.hasPriorAntigravitySession(for: project.path) ? .continueSession : .newSession)
            default: onLaunchTerminal()
            }
        }
        .onTapGesture(count: 1) {
            onSelect()
        }
        .contextMenu {
            Button {
                onLaunchTerminal()
            } label: {
                Label("Terminalde aç", systemImage: "terminal")
            }

            if claudeOn || agyOn { Divider() }

            if claudeOn {
                Button {
                    onLaunchToolDirect(.claude, .continueSession)
                } label: {
                    Label("Claude ile devam et", systemImage: "arrow.clockwise.circle")
                }
                .disabled(!project.hasClaudeSession)

                Button {
                    onLaunchToolDirect(.claude, .newSession)
                } label: {
                    Label("Claude ile yeni oturum", systemImage: "plus.circle")
                }
            }

            if agyOn {
                Button {
                    onLaunchToolDirect(.antigravity, .continueSession)
                } label: {
                    Label("Antigravity ile devam et", systemImage: "arrow.clockwise.circle")
                }

                Button {
                    onLaunchToolDirect(.antigravity, .newSession)
                } label: {
                    Label("Antigravity ile yeni oturum", systemImage: "plus.circle")
                }
            }

            Divider()

            Button {
                onTogglePin()
            } label: {
                Label(
                    isPinned ? "Sabitlemeyi kaldır" : "Sabitle",
                    systemImage: isPinned ? "pin.slash" : "pin"
                )
            }

            Divider()

            Button {
                onRevealInFinder()
            } label: {
                Label("Finder'da göster", systemImage: "folder")
            }

            if isVSCodeAvailable {
                Button {
                    onOpenInVSCode()
                } label: {
                    Label("VS Code'da aç", systemImage: "chevron.left.forwardslash.chevron.right")
                }
            }

            Button {
                onCopyPath()
            } label: {
                Label("Yolu kopyala", systemImage: "doc.on.doc")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(accessibilityDescription)
    }

    private var accessibilityDescription: String {
        var parts = [project.name, project.kind.displayName]
        if let branch = project.gitBranch {
            parts.append("dal \(branch)")
        }
        if isOpenInTab {
            parts.append("sekmede açık")
        }
        parts.append(ProjectScanner.relativeModifiedString(for: project.modifiedAt))
        return parts.joined(separator: ", ")
    }

    private var projectKindTile: some View {
        let tint = ProjectKindStyle.color(for: project.kind)
        return ZStack {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(tint.opacity(colorScheme == .dark ? 0.16 : 0.12))
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(tint.opacity(colorScheme == .dark ? 0.24 : 0.18), lineWidth: 0.5)
                )

            Image(systemName: project.kind.iconName)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(tint)
        }
        .frame(width: 22, height: 22)
        .help(project.kind.displayName)
    }

    private func gitBranchChip(_ branch: String) -> some View {
        Text(branch)
            .font(.system(size: 9.5, weight: .medium, design: .monospaced))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .truncationMode(.tail)
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .background(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.06))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.07), lineWidth: 0.5)
            )
            .frame(maxWidth: 88, alignment: .leading)
            .layoutPriority(-1)
            .help("Git dalı: \(branch)")
    }

    private var resumableToolLogos: some View {
        HStack(spacing: 4) {
            ForEach(project.resumableTools, id: \.self) { tool in
                ToolLogoView(
                    tool: tool,
                    size: 11,
                    tint: Color.secondary.opacity(colorScheme == .dark ? 0.68 : 0.62),
                    fallbackWeight: .medium,
                    fallbackScale: 0.85
                )
                .help("Devam edilebilir \(tool.displayName) oturumu")
            }
        }
        .padding(.trailing, 2)
    }

    private var actionButtons: some View {
        HStack(spacing: 2) {
            Button {
                onTogglePin()
            } label: {
                Image(systemName: isPinned ? "pin.fill" : "pin")
                    .font(.system(size: 10, weight: .medium))
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(ActionChipButtonStyle(tint: isPinned ? accentColor : .primary, tintAtRest: isPinned))
            .help(isPinned ? "Sabitlemeyi kaldır" : "Sabitle")
            .accessibilityLabel(isPinned ? "Sabitlemeyi kaldır: \(project.name)" : "Sabitle: \(project.name)")

            Button {
                onLaunchTerminal()
            } label: {
                Image(systemName: "terminal")
                    .font(.system(size: 10.5, weight: .medium))
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(ActionChipButtonStyle(tint: .primary))
            .help("Terminalde aç (\(project.name))")
            .accessibilityLabel("Terminalde aç: \(project.name)")

            if claudeOn {
            Button {
                showClaudePopover = true
            } label: {
                ToolLogoView(tool: .claude, size: 12.5, fallbackWeight: .medium, fallbackScale: 0.85)
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(ActionChipButtonStyle(tint: SessionBadgeStyle.claudeColor, tintAtRest: true))
            .help("Claude ile aç (\(project.name))")
            .accessibilityLabel("Claude ile aç: \(project.name)")
            .popover(isPresented: $showClaudePopover, arrowEdge: .leading) {
                ToolLaunchPopover(
                    project: project,
                    kind: .claude,
                    onLaunch: { binaryPath, mode in
                        showClaudePopover = false
                        onLaunchTool(.claude, binaryPath, mode)
                    }
                )
            }
            }

            if agyOn {
            Button {
                showAntigravityPopover = true
            } label: {
                ToolLogoView(tool: .antigravity, size: 12.5, fallbackWeight: .medium, fallbackScale: 0.82)
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(ActionChipButtonStyle(tint: SessionBadgeStyle.antigravityColor, tintAtRest: true))
            .help("Antigravity ile aç (\(project.name))")
            .accessibilityLabel("Antigravity ile aç: \(project.name)")
            .popover(isPresented: $showAntigravityPopover, arrowEdge: .leading) {
                ToolLaunchPopover(
                    project: project,
                    kind: .antigravity,
                    onLaunch: { binaryPath, mode in
                        showAntigravityPopover = false
                        onLaunchTool(.antigravity, binaryPath, mode)
                    }
                )
            }
            }
        }
    }

    @ViewBuilder
    private var rowBackground: some View {
        if isSelected {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(accentColor.opacity(colorScheme == .dark ? 0.20 : 0.14))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(accentColor.opacity(0.38), lineWidth: 1)
                )
        } else if isHovered || showClaudePopover || showAntigravityPopover {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(
                    isOpenInTab
                        ? accentColor.opacity(colorScheme == .dark ? 0.12 : 0.09)
                        : Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.06)
                )
        } else if isOpenInTab {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(accentColor.opacity(colorScheme == .dark ? 0.08 : 0.055))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(accentColor.opacity(colorScheme == .dark ? 0.18 : 0.14), lineWidth: 0.75)
                )
        } else {
            Color.clear
        }
    }
}

// MARK: - Resizable Left Edge Handle

struct SidebarResizeHandle: View {
    @Binding var sidebarWidth: Double
    let isDark: Bool
    var accentColor: Color = .accentColor
    let onReset: () -> Void

    @ViewState private var dragStartWidth: Double?
    @ViewState private var isHovered: Bool = false
    @ViewState private var cursorPushed: Bool = false

    private var isActive: Bool {
        isHovered || dragStartWidth != nil
    }

    var body: some View {
        ZStack {
            Color.clear
            Rectangle()
                .fill(
                    isActive
                        ? accentColor.opacity(isDark ? 0.65 : 0.55)
                        : Color.primary.opacity(isDark ? 0.16 : 0.14)
                )
                .frame(width: isActive ? 2 : 1)
        }
        .frame(width: 7)
        .contentShape(Rectangle())
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.1)) {
                isHovered = hovering
            }
            syncCursor(active: hovering || dragStartWidth != nil)
        }
        .onDisappear {
            syncCursor(active: false)
        }
        .onTapGesture(count: 2) {
            withAnimation(.easeOut(duration: 0.15)) {
                onReset()
            }
        }
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .global)
                .onChanged { value in
                    if dragStartWidth == nil {
                        dragStartWidth = sidebarWidth
                        syncCursor(active: true)
                    }
                    let start = dragStartWidth ?? sidebarWidth
                    let proposed = start - Double(value.translation.width)
                    sidebarWidth = SidebarLayoutConfig.clampWidth(proposed)
                }
                .onEnded { _ in
                    dragStartWidth = nil
                    syncCursor(active: isHovered)
                }
        )
        .help("Panel genişliğini değiştirmek için sürükleyin (sıfırlamak için çift tıklayın)")
        .accessibilityLabel("Projeler paneli genişlik ayarı")
    }

    private func syncCursor(active: Bool) {
        if active && !cursorPushed {
            NSCursor.resizeLeftRight.push()
            cursorPushed = true
        } else if !active && cursorPushed {
            NSCursor.pop()
            cursorPushed = false
        }
    }
}

// MARK: - Tool Launch Popover

private struct ToolLaunchPopover: View {
    let project: Project
    let kind: SessionKind
    let onLaunch: (String, LaunchMode) -> Void

    @ViewState private var resolvedBinary: String?
    @ViewState private var hasPriorClaudeSession: Bool = false
    @ViewState private var didInspect: Bool = false
    @ViewState private var inlineError: String?

    private var binaryName: String {
        kind.binaryName ?? ""
    }

    private var accentColor: Color {
        switch kind {
        case .claude: return SessionBadgeStyle.claudeColor
        case .antigravity: return SessionBadgeStyle.antigravityColor
        case .terminal: return .accentColor
        }
    }

    private var iconName: String {
        switch kind {
        case .claude: return "sparkles"
        case .antigravity: return "paperplane.fill"
        case .terminal: return "terminal"
        }
    }

    private var canContinue: Bool {
        guard resolvedBinary != nil else { return false }
        if kind == .claude {
            return hasPriorClaudeSession
        }
        return true
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Group {
                    if let tool = CLITool(sessionKind: kind) {
                        ToolLogoView(tool: tool, size: 14, tint: accentColor)
                    } else {
                        Image(systemName: iconName)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(accentColor)
                    }
                }
                .frame(width: 24, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(accentColor.opacity(0.14))
                )

                VStack(alignment: .leading, spacing: 1) {
                    Text(kind.displayName)
                        .font(.system(size: 12.5, weight: .semibold))
                    Text(project.name)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            if let inlineError {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.orange)
                        .padding(.top, 1)

                    Text(inlineError)
                        .font(.system(size: 11))
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color.orange.opacity(0.12))
                )
            }

            VStack(spacing: 4) {
                PopoverActionButton(
                    title: "Kaldığı yerden devam et",
                    subtitle: kind == .claude && didInspect && !hasPriorClaudeSession
                        ? "Önceki oturum bulunamadı"
                        : "\(binaryName) --continue",
                    icon: "arrow.clockwise.circle",
                    accent: accentColor,
                    isDisabled: !didInspect || !canContinue
                ) {
                    launch(mode: .continueSession)
                }

                PopoverActionButton(
                    title: "Yeni oturum başlat",
                    subtitle: binaryName,
                    icon: "plus.circle",
                    accent: accentColor,
                    isDisabled: !didInspect || resolvedBinary == nil
                ) {
                    launch(mode: .newSession)
                }
            }
            if kind == .claude { RemoteControlToggle() }
        }
        .padding(12)
        .frame(width: 248)
        .task {
            let name = binaryName
            let projectPath = project.path
            let isClaude = kind == .claude

            let result = await Task.detached(priority: .userInitiated) { () -> (String?, Bool) in
                let binary = Launcher.resolveBinary(name)
                let prior = isClaude ? Launcher.hasPriorClaudeSession(for: projectPath) : true
                return (binary, prior)
            }.value

            resolvedBinary = result.0
            hasPriorClaudeSession = result.1
            didInspect = true

            if result.0 == nil {
                inlineError = "`\(name)` bulunamadı. Login shell PATH veya ~/.local/bin/\(name) konumunu kontrol edin."
            } else {
                inlineError = nil
            }
        }
    }

    private func launch(mode: LaunchMode) {
        guard let binary = resolvedBinary else {
            inlineError = "`\(binaryName)` bulunamadı. Login shell PATH veya ~/.local/bin/\(binaryName) konumunu kontrol edin."
            return
        }
        onLaunch(binary, mode)
    }
}

private struct PopoverActionButton: View {
    let title: String
    let subtitle: String
    let icon: String
    let accent: Color
    let isDisabled: Bool
    let action: () -> Void

    @ViewState private var isHovered: Bool = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(isDisabled ? Color.secondary.opacity(0.45) : accent)
                    .frame(width: 20)

                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(isDisabled ? .secondary : .primary)

                    Text(subtitle)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer()
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isHovered && !isDisabled ? Color.primary.opacity(0.08) : Color.clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.55 : 1.0)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.1)) {
                isHovered = hovering
            }
        }
        .accessibilityLabel(title)
    }
}

// MARK: - Styling

enum ProjectKindStyle {
    static func color(for kind: ProjectKind) -> Color {
        switch kind {
        case .swift: return Color(red: 0.94, green: 0.42, blue: 0.25)
        case .node: return Color(red: 0.34, green: 0.72, blue: 0.38)
        case .python: return Color(red: 0.29, green: 0.58, blue: 0.88)
        case .go: return Color(red: 0.16, green: 0.69, blue: 0.78)
        case .rust: return Color(red: 0.84, green: 0.46, blue: 0.24)
        case .xcode: return Color(red: 0.18, green: 0.52, blue: 0.96)
        case .docker: return Color(red: 0.14, green: 0.59, blue: 0.91)
        case .folder: return Color.secondary
        }
    }
}

enum SessionBadgeStyle {
    static let claudeColor = Color(red: 0.88, green: 0.49, blue: 0.34)
    static let antigravityColor = Color(red: 0.37, green: 0.62, blue: 0.99)
    static let codexColor = Color(red: 0.25, green: 0.74, blue: 0.49)
    static let geminiColor = Color(red: 0.65, green: 0.47, blue: 0.96)

    static func color(for tool: CLITool) -> Color {
        switch tool {
        case .claude: return claudeColor
        case .antigravity: return antigravityColor
        case .codex: return codexColor
        case .gemini: return geminiColor
        }
    }
}

struct ActionChipButtonStyle: ButtonStyle {
    let tint: Color
    var tintAtRest: Bool = false
    @ViewState private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(
                isHovered ? tint : (tintAtRest ? tint.opacity(0.84) : Color.secondary)
            )
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(
                        configuration.isPressed
                            ? tint.opacity(0.22)
                            : (isHovered ? tint.opacity(0.14) : Color.clear)
                    )
            )
            .onHover { hovering in
                withAnimation(.easeOut(duration: 0.1)) {
                    isHovered = hovering
                }
            }
    }
}

struct SubtleIconButtonStyle: ButtonStyle {
    @ViewState private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(
                        configuration.isPressed
                            ? Color.primary.opacity(0.14)
                            : (isHovered ? Color.primary.opacity(0.08) : Color.clear)
                    )
            )
            .onHover { hovering in
                withAnimation(.easeOut(duration: 0.1)) {
                    isHovered = hovering
                }
            }
    }
}
