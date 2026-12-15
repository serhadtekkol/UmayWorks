import Foundation

enum ProjectKind: String, CaseIterable, Hashable, Sendable {
    case swift
    case node
    case python
    case go
    case rust
    case xcode
    case docker
    case folder

    var displayName: String {
        switch self {
        case .swift: return "Swift"
        case .node: return "Node / JS"
        case .python: return "Python"
        case .go: return "Go"
        case .rust: return "Rust"
        case .xcode: return "Xcode"
        case .docker: return "Docker"
        case .folder: return "Klasör"
        }
    }

    var iconName: String {
        switch self {
        case .swift: return "swift"
        case .node: return "hexagon.fill"
        case .python: return "curlybraces"
        case .go: return "hare.fill"
        case .rust: return "gearshape.2.fill"
        case .xcode: return "hammer.fill"
        case .docker: return "shippingbox.fill"
        case .folder: return "folder.fill"
        }
    }
}

struct Project: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let path: String
    let parentName: String
    let modifiedAt: Date
    let kind: ProjectKind
    let gitBranch: String?
    let hasClaudeSession: Bool

    init(
        id: String,
        name: String,
        path: String,
        parentName: String,
        modifiedAt: Date,
        kind: ProjectKind = .folder,
        gitBranch: String? = nil,
        hasClaudeSession: Bool = false
    ) {
        self.id = id
        self.name = name
        self.path = path
        self.parentName = parentName
        self.modifiedAt = modifiedAt
        self.kind = kind
        self.gitBranch = gitBranch
        self.hasClaudeSession = hasClaudeSession
    }

    var url: URL {
        URL(fileURLWithPath: path, isDirectory: true)
    }

    var resumableTools: [CLITool] {
        hasClaudeSession ? [.claude] : []
    }
}

struct ProjectGroup: Identifiable, Hashable, Sendable {
    let id: String
    let parentName: String
    let projects: [Project]
    let latestModified: Date
}

enum ProjectScanner {
    static let manifestNames: Set<String> = [
        ".git",
        "Package.swift",
        "package.json",
        "Cargo.toml",
        "pyproject.toml",
        "requirements.txt",
        "setup.py",
        "go.mod",
        "Makefile",
        "CMakeLists.txt",
        "Gemfile",
        "pom.xml",
        "build.gradle",
        "build.gradle.kts",
        "composer.json",
        "mix.exs",
        "flake.nix",
        "deno.json",
        "pubspec.yaml",
        "project.yml",
        "SPEC.md"
    ]

    private static let dockerMarkerNames: Set<String> = [
        "Dockerfile",
        "compose.yaml",
        "compose.yml",
        "docker-compose.yaml",
        "docker-compose.yml"
    ]

    private struct CachedMetadata: Sendable {
        let dirMtime: Date?
        let gitHeadMtime: Date?
        let kind: ProjectKind
        let gitBranch: String?
    }

    private static let cacheLock = NSLock()
    private static var metadataCache: [String: CachedMetadata] = [:]

    static func clearMetadataCache() {
        cacheLock.lock()
        metadataCache.removeAll()
        cacheLock.unlock()
    }

    static func cachedMetadataCount() -> Int {
        cacheLock.lock()
        let count = metadataCache.count
        cacheLock.unlock()
        return count
    }

    /// Returns `~/Projeler` (falling back to `~/projeler` on case-sensitive volumes if needed).
    static func defaultRootURL() -> URL {
        let home = FileManager.userHome
        let capitalized = home.appendingPathComponent("Projeler", isDirectory: true)
        if FileManager.default.fileExists(atPath: capitalized.path) {
            return capitalized
        }
        let lowercase = home.appendingPathComponent("projeler", isDirectory: true)
        if FileManager.default.fileExists(atPath: lowercase.path) {
            return lowercase
        }
        return capitalized
    }

    /// Formats a group header without ASCII uppercasing so Turkish characters (`i`, `ı`, `ğ`, `ş`, ...) remain intact.
    static func displayGroupHeader(for parentName: String) -> String {
        parentName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Scans `root` for:
    /// - depth-1 directories containing `.git` or a known project manifest,
    /// - every non-hidden directory at depth 2 under non-project depth-1 directories.
    /// Hidden directories (starting with `.`) are skipped.
    /// Results are grouped by parent folder and sorted by last modified (newest first).
    static func scan(
        root: URL = defaultRootURL(),
        claudeProjectsDir: URL? = nil
    ) -> [ProjectGroup] {
        let fm = FileManager.default
        guard let depth1Dirs = visibleSubdirectories(of: root, using: fm) else {
            return []
        }

        let existingClaudeSessions = Launcher.existingClaudeSessionDirectoryNames(
            claudeProjectsDir: claudeProjectsDir
        )
        var discovered: [Project] = []

        for dir1 in depth1Dirs {
            if isProjectDirectory(dir1, using: fm) {
                let project = makeProject(
                    url: dir1,
                    parentName: root.lastPathComponent,
                    existingClaudeSessions: existingClaudeSessions,
                    using: fm
                )
                discovered.append(project)
            } else if let depth2Dirs = visibleSubdirectories(of: dir1, using: fm) {
                let parentName = dir1.lastPathComponent
                for dir2 in depth2Dirs {
                    let project = makeProject(
                        url: dir2,
                        parentName: parentName,
                        existingClaudeSessions: existingClaudeSessions,
                        using: fm
                    )
                    discovered.append(project)
                }
            }
        }

        return groupAndSort(discovered)
    }

    static func filter(groups: [ProjectGroup], query: String) -> [ProjectGroup] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return groups }

        return groups.compactMap { group in
            let matches = group.projects.filter { project in
                matchesQuery(project, query: trimmed)
            }
            guard !matches.isEmpty else { return nil }
            let latest = matches.map(\.modifiedAt).max() ?? group.latestModified
            return ProjectGroup(
                id: group.id,
                parentName: group.parentName,
                projects: matches,
                latestModified: latest
            )
        }
    }

    static func matchesQuery(_ project: Project, query: String) -> Bool {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        if project.name.localizedCaseInsensitiveContains(trimmed) {
            return true
        }
        if project.parentName.localizedCaseInsensitiveContains(trimmed) {
            return true
        }
        if let branch = project.gitBranch, branch.localizedCaseInsensitiveContains(trimmed) {
            return true
        }
        return false
    }

    static func isProjectOpen(_ projectPath: String, openTabDirectories: Set<String>) -> Bool {
        guard !openTabDirectories.isEmpty else { return false }
        let normalizedProject = normalizePath(projectPath)
        let prefix = normalizedProject.hasSuffix("/") ? normalizedProject : normalizedProject + "/"
        for dir in openTabDirectories {
            let normalizedDir = normalizePath(dir)
            if normalizedDir == normalizedProject || normalizedDir.hasPrefix(prefix) {
                return true
            }
        }
        return false
    }

    /// Detects the project type from top-level marker files in `directory`.
    static func detectProjectKind(in directory: URL, using fm: FileManager = .default) -> ProjectKind {
        guard let entryNames = try? fm.contentsOfDirectory(atPath: directory.path) else {
            return .folder
        }
        return detectProjectKind(entryNames: entryNames)
    }

    static func detectProjectKind(entryNames: [String]) -> ProjectKind {
        let nameSet = Set(entryNames)

        if nameSet.contains("Package.swift") {
            return .swift
        }
        if nameSet.contains("package.json") {
            return .node
        }
        if nameSet.contains("pyproject.toml") || nameSet.contains("requirements.txt") {
            return .python
        }
        if nameSet.contains("go.mod") {
            return .go
        }
        if nameSet.contains("Cargo.toml") {
            return .rust
        }
        if entryNames.contains(where: { $0.lowercased().hasSuffix(".xcodeproj") }) {
            return .xcode
        }
        if !nameSet.isDisjoint(with: dockerMarkerNames) {
            return .docker
        }
        return .folder
    }

    /// Parses the text of `.git/HEAD` into a branch name or detached short SHA (7 chars).
    static func parseGitHeadContent(_ content: String) -> String? {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if trimmed.hasPrefix("ref:") {
            let rawRef = trimmed.dropFirst(4).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !rawRef.isEmpty else { return nil }
            if rawRef.hasPrefix("refs/heads/") {
                let branch = String(rawRef.dropFirst("refs/heads/".count))
                return branch.isEmpty ? nil : branch
            }
            if rawRef.hasPrefix("refs/") {
                let shortRef = String(rawRef.dropFirst("refs/".count))
                return shortRef.isEmpty ? nil : shortRef
            }
            return rawRef
        }

        // Detached HEAD: expect a hexadecimal commit SHA (at least 7 hex chars).
        if trimmed.count >= 7 && trimmed.allSatisfy({ $0.isASCII && $0.isHexDigit }) {
            return String(trimmed.prefix(7))
        }

        return nil
    }

    /// Reads `.git/HEAD` directly (no `git` subprocess) to extract the current branch or short SHA.
    static func readGitBranch(in directory: URL, using fm: FileManager = .default) -> String? {
        guard let headURL = resolveGitHeadURL(in: directory, using: fm),
              let content = try? String(contentsOf: headURL, encoding: .utf8) else {
            return nil
        }
        return parseGitHeadContent(content)
    }

    static func relativeModifiedString(for date: Date, relativeTo now: Date = Date()) -> String {
        let interval = now.timeIntervalSince(date)
        if interval >= 0 && interval < 60 {
            return "az önce"
        }
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "tr_TR")
        formatter.unitsStyle = .full
        formatter.dateTimeStyle = .numeric
        return formatter.localizedString(for: date, relativeTo: now)
    }

    // MARK: - Helpers

    private static func visibleSubdirectories(of directory: URL, using fm: FileManager) -> [URL]? {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isHiddenKey, .contentModificationDateKey]
        guard let items = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }

        return items.filter { url in
            guard !url.lastPathComponent.hasPrefix(".") else { return false }
            var isDir: ObjCBool = false
            return fm.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
        }
    }

    private static func isProjectDirectory(_ directory: URL, using fm: FileManager) -> Bool {
        for manifest in manifestNames {
            if fm.fileExists(atPath: directory.appendingPathComponent(manifest).path) {
                return true
            }
        }
        // Container folders (e.g. ~/Projeler/yeniprojeler) hold only subfolders; any loose file means it is a project itself.
        let entries = (try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles])) ?? []
        return entries.contains { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
    }

    /// Builds a project for any folder, also outside the scan root (user-added projects).
    static func project(at url: URL) -> Project? {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else { return nil }
        return makeProject(
            url: url,
            parentName: url.deletingLastPathComponent().lastPathComponent,
            existingClaudeSessions: Launcher.existingClaudeSessionDirectoryNames(claudeProjectsDir: nil),
            using: .default
        )
    }

    private static func makeProject(
        url: URL,
        parentName: String,
        existingClaudeSessions: Set<String>,
        using fm: FileManager
    ) -> Project {
        let standardized = url.standardizedFileURL.path
        let dirMtime = modificationDate(for: url)
        let headURL = resolveGitHeadURL(in: url, using: fm)
        let gitHeadMtime = headURL.flatMap(modificationDate(for:))
        let modifiedAt = effectiveModificationDate(for: url, dirMtime: dirMtime, using: fm)

        let metadata = cachedOrInspectedMetadata(
            for: url,
            standardizedPath: standardized,
            dirMtime: dirMtime,
            headURL: headURL,
            gitHeadMtime: gitHeadMtime,
            using: fm
        )

        let hasClaude = Launcher.hasPriorClaudeSession(
            for: standardized,
            existingSessionNames: existingClaudeSessions
        )

        return Project(
            id: standardized,
            name: url.lastPathComponent,
            path: standardized,
            parentName: parentName,
            modifiedAt: modifiedAt,
            kind: metadata.kind,
            gitBranch: metadata.gitBranch,
            hasClaudeSession: hasClaude
        )
    }

    private static func cachedOrInspectedMetadata(
        for directory: URL,
        standardizedPath: String,
        dirMtime: Date?,
        headURL: URL?,
        gitHeadMtime: Date?,
        using fm: FileManager
    ) -> CachedMetadata {
        cacheLock.lock()
        if let cached = metadataCache[standardizedPath],
           cached.dirMtime == dirMtime,
           cached.gitHeadMtime == gitHeadMtime {
            cacheLock.unlock()
            return cached
        }
        cacheLock.unlock()

        let kind = detectProjectKind(in: directory, using: fm)
        let branch: String?
        if let headURL, let content = try? String(contentsOf: headURL, encoding: .utf8) {
            branch = parseGitHeadContent(content)
        } else {
            branch = nil
        }

        let fresh = CachedMetadata(
            dirMtime: dirMtime,
            gitHeadMtime: gitHeadMtime,
            kind: kind,
            gitBranch: branch
        )

        cacheLock.lock()
        metadataCache[standardizedPath] = fresh
        cacheLock.unlock()
        return fresh
    }

    private static func resolveGitHeadURL(in directory: URL, using fm: FileManager) -> URL? {
        let gitEntry = directory.appendingPathComponent(".git")
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: gitEntry.path, isDirectory: &isDir) else {
            return nil
        }

        if isDir.boolValue {
            let headURL = gitEntry.appendingPathComponent("HEAD")
            return fm.fileExists(atPath: headURL.path) ? headURL : nil
        }

        // Support git worktrees / submodules where `.git` is a file containing `gitdir: <path>`.
        guard let content = try? String(contentsOf: gitEntry, encoding: .utf8) else {
            return nil
        }
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("gitdir:") else { return nil }
        let rawPath = trimmed.dropFirst("gitdir:".count).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawPath.isEmpty else { return nil }

        let resolvedGitDir: URL
        if rawPath.hasPrefix("/") {
            resolvedGitDir = URL(fileURLWithPath: rawPath, isDirectory: true)
        } else {
            resolvedGitDir = directory.appendingPathComponent(rawPath, isDirectory: true).standardizedFileURL
        }
        let headURL = resolvedGitDir.appendingPathComponent("HEAD")
        return fm.fileExists(atPath: headURL.path) ? headURL : nil
    }

    private static func modificationDate(for url: URL) -> Date? {
        try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }

    private static func effectiveModificationDate(
        for directory: URL,
        dirMtime: Date?,
        using fm: FileManager
    ) -> Date {
        var latest = dirMtime ?? .distantPast

        let gitIndex = directory.appendingPathComponent(".git/index")
        if let gitDate = modificationDate(for: gitIndex), gitDate > latest {
            latest = gitDate
        }
        if let fileDate = newestFileDate(in: directory, using: fm), fileDate > latest {
            latest = fileDate
        }
        return latest
    }

    /// Editing a file in a subfolder never touches the project folder's own mtime, so look inside.
    /// shortcut: depth 6 / 20k entries cap and a fixed skip list, upgrade to FSEvents if large repos lag.
    static func newestFileDate(in directory: URL, using fm: FileManager = .default) -> Date? {
        let skip: Set<String> = ["node_modules", "build", "dist", "DerivedData", "Pods", "target", "vendor", "__pycache__", "venv"]
        guard let walker = fm.enumerator(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey, .isDirectoryKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return nil }
        var newest: Date?
        var visited = 0
        for case let url as URL in walker {
            visited += 1
            if visited > 20_000 { break }
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .isDirectoryKey])
            if values?.isDirectory == true {
                if skip.contains(url.lastPathComponent) || walker.level >= 6 { walker.skipDescendants() }
                continue
            }
            if let date = values?.contentModificationDate, date > (newest ?? .distantPast) { newest = date }
        }
        return newest
    }

    private static func normalizePath(_ path: String) -> String {
        var normalized = URL(fileURLWithPath: path).standardizedFileURL.path
        while normalized.count > 1 && normalized.hasSuffix("/") {
            normalized.removeLast()
        }
        return normalized
    }

    private static func groupAndSort(_ projects: [Project]) -> [ProjectGroup] {
        let grouped = Dictionary(grouping: projects, by: \.parentName)
        return grouped.map { parentName, items in
            let sortedProjects = items.sorted { lhs, rhs in
                if lhs.modifiedAt != rhs.modifiedAt {
                    return lhs.modifiedAt > rhs.modifiedAt
                }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
            let latest = sortedProjects.first?.modifiedAt ?? .distantPast
            return ProjectGroup(
                id: parentName,
                parentName: parentName,
                projects: sortedProjects,
                latestModified: latest
            )
        }
        .sorted { lhs, rhs in
            if lhs.latestModified != rhs.latestModified {
                return lhs.latestModified > rhs.latestModified
            }
            return lhs.parentName.localizedStandardCompare(rhs.parentName) == .orderedAscending
        }
    }
}
