import AppKit
import SwiftUI

// MARK: - Git status

struct GitInfo: Equatable, Sendable {
    var hasRemote: Bool
    /// Commits on HEAD that no remote branch contains ("not pushed").
    var unpushed: Int
    /// Changed + untracked files in the working tree.
    var changes: Int
    var hasCommits: Bool

    enum State { case clean, unpushed, dirty, noRemote, noCommits }

    var state: State {
        if !hasCommits { return .noCommits }
        if changes > 0 { return .dirty }
        if !hasRemote { return .noRemote }
        if unpushed > 0 { return .unpushed }
        return .clean
    }
}

enum GitStatusReader {
    static func read(path: String) -> GitInfo? {
        guard FileManager.default.fileExists(atPath: (path as NSString).appendingPathComponent(".git")) else { return nil }
        guard let status = git(path, ["status", "--porcelain"]) else { return nil }
        let changes = status.split(separator: "\n").count
        let remotes = git(path, ["remote"])?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let head = git(path, ["rev-parse", "--verify", "-q", "HEAD"]) != nil
        var unpushed = 0
        if head, !remotes.isEmpty {
            unpushed = Int(git(path, ["rev-list", "--count", "HEAD", "--not", "--remotes"])?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? "") ?? 0
        }
        return GitInfo(hasRemote: !remotes.isEmpty, unpushed: unpushed, changes: changes, hasCommits: head)
    }

    /// Runs git without network access; nil on non-zero exit.
    private static func git(_ path: String, _ args: [String]) -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        p.arguments = ["-C", path] + args
        p.environment = ProcessInfo.processInfo.environment.merging(["GIT_OPTIONAL_LOCKS": "0"]) { _, new in new }
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return p.terminationStatus == 0 ? String(decoding: data, as: UTF8.self) : nil
    }
}

@MainActor
final class DashboardModel: ObservableObject {
    @Published var git: [String: GitInfo] = [:]
    @Published var isLoading = false

    func refresh(paths: [String]) {
        guard !isLoading else { return }
        isLoading = true
        Task.detached(priority: .utility) {
            var result: [String: GitInfo] = [:]
            let lock = NSLock()
            DispatchQueue.concurrentPerform(iterations: paths.count) { i in
                guard let info = GitStatusReader.read(path: paths[i]) else { return }
                lock.lock(); result[paths[i]] = info; lock.unlock()
            }
            let final = result
            await MainActor.run { [weak self] in
                self?.git = final
                self?.isLoading = false
            }
        }
    }
}

// MARK: - View

enum ProjectColor: String, CaseIterable {
    case red, orange, yellow, green, blue, purple, gray

    var title: String {
        switch self {
        case .red: return "Kırmızı"
        case .orange: return "Turuncu"
        case .yellow: return "Sarı"
        case .green: return "Yeşil"
        case .blue: return "Mavi"
        case .purple: return "Mor"
        case .gray: return "Gri"
        }
    }

    var color: Color {
        switch self {
        case .red: return .red
        case .orange: return .orange
        case .yellow: return .yellow
        case .green: return .green
        case .blue: return .blue
        case .purple: return .purple
        case .gray: return .gray
        }
    }
}

struct DashboardView: View {
    @ObservedObject var projects: ProjectsViewModel
    @StateObject private var model = DashboardModel()
    let onOpenTerminal: (Project) -> Void
    let onOpenTool: (Project, SessionKind, LaunchMode) -> Void
    /// Pre-computed git status for offscreen rendering (`--render-dashboard`); nil in the app.
    var previewGit: [String: GitInfo]? = nil
    /// nil hides the "Uzak Mac'ler" section (offscreen render).
    var onOpenRemote: ((RemoteTarget) -> Void)? = nil
    var onRemoteKeySetup: ((_ user: String, _ host: String) -> Void)? = nil

    private var gitStatus: [String: GitInfo] { previewGit ?? model.git }

    enum Filter: String { case all, unpushed, dirty }
    @ViewState private var filter: Filter = .all

    private var allProjects: [Project] {
        var seen = Set<String>()
        var list: [Project] = []
        for p in projects.groups.flatMap(\.projects) + projects.pinnedProjects where seen.insert(p.path).inserted {
            list.append(p)
        }
        // Pinned first (in pin order), then most recently used.
        let pinOrder = Dictionary(uniqueKeysWithValues: projects.pinnedPaths.enumerated().map { ($1, $0) })
        return list.sorted { a, b in
            switch (pinOrder[a.path], pinOrder[b.path]) {
            case let (x?, y?): return x < y
            case (_?, nil): return true
            case (nil, _?): return false
            default: return lastActivity(a) > lastActivity(b)
            }
        }
    }

    private func lastActivity(_ p: Project) -> Date {
        max(projects.lastOpened[p.path] ?? .distantPast, p.modifiedAt)
    }

    private func matches(_ p: Project, _ f: Filter) -> Bool {
        switch f {
        case .all: return true
        case .unpushed: return (gitStatus[p.path]?.unpushed ?? 0) > 0
        case .dirty: return (gitStatus[p.path]?.changes ?? 0) > 0
        }
    }

    var body: some View {
        let all = allProjects
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let onOpenRemote, let onRemoteKeySetup {
                    RemoteMacsSection(onOpen: onOpenRemote, onSetup: onRemoteKeySetup)
                }
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    Text("Projeler").font(.system(size: 20, weight: .bold))
                    filterChip("Tümü", count: all.count, tint: .secondary, .all)
                    filterChip("Push bekleyen", count: all.filter { matches($0, .unpushed) }.count, tint: .orange, .unpushed)
                    filterChip("Değişiklik var", count: all.filter { matches($0, .dirty) }.count, tint: .yellow, .dirty)
                    Spacer()
                    Button {
                        projects.refresh(invalidatePathCache: true)
                        model.refresh(paths: all.map(\.path))
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(.borderless)
                    .disabled(model.isLoading)
                    .help("Yenile")
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 200, maximum: 280), spacing: 10)], spacing: 10) {
                    ForEach(all.filter { matches($0, filter) }) { project in
                        ProjectCard(
                            project: project,
                            git: gitStatus[project.path],
                            lastOpened: projects.lastOpened[project.path],
                            isPinned: projects.isPinned(project),
                            tag: projects.color(for: project),
                            onOpenTerminal: { onOpenTerminal(project) },
                            onOpenTool: { kind, mode in onOpenTool(project, kind, mode) },
                            onTogglePin: { projects.togglePin(for: project) },
                            onSetColor: { projects.setColor($0, for: project) }
                        )
                    }
                }
            }
            .padding(24)
        }
        .onAppear { if previewGit == nil { model.refresh(paths: all.map(\.path)) } }
        .onChange(of: all.map(\.path)) { _, paths in model.refresh(paths: paths) }
    }

    private func filterChip(_ title: String, count: Int, tint: Color, _ f: Filter) -> some View {
        let active = filter == f
        return Button {
            filter = (active && f != .all) ? .all : f
        } label: {
            HStack(spacing: 5) {
                if f != .all { Circle().fill(tint).frame(width: 6, height: 6) }
                Text(title)
                Text("\(count)").foregroundStyle(.secondary)
            }
            .font(.system(size: 12, weight: active ? .semibold : .regular))
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(Capsule().fill(Color.primary.opacity(active ? 0.12 : 0.0)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

private struct ProjectCard: View {
    let project: Project
    let git: GitInfo?
    let lastOpened: Date?
    let isPinned: Bool
    let tag: ProjectColor?
    let onOpenTerminal: () -> Void
    let onOpenTool: (SessionKind, LaunchMode) -> Void
    let onTogglePin: () -> Void
    let onSetColor: (ProjectColor?) -> Void

    @ViewState private var isHovered = false
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(AIToolSettings.key) private var disabledTools = ""
    private var claudeOn: Bool { AIToolSettings.isEnabled(.claude, disabled: disabledTools) }
    private var agyOn: Bool { AIToolSettings.isEnabled(.antigravity, disabled: disabledTools) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: project.kind.iconName)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 16)
                Text(project.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                if isPinned {
                    Image(systemName: "pin.fill").font(.system(size: 9)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if isHovered { actions } else if project.hasClaudeSession && claudeOn {
                    ToolLogoView(tool: .claude, size: 11, tint: .secondary)
                }
            }
            .frame(height: 20)

            statusLine

            Text(timeText)
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, tag == nil ? 0 : 3)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(isHovered ? 0.08 : (colorScheme == .dark ? 0.045 : 0.035)))
        )
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill((tag?.color ?? .clear).opacity(colorScheme == .dark ? 0.16 : 0.12))
        )
        .overlay(alignment: .leading) {
            if let tag {
                UnevenRoundedRectangle(topLeadingRadius: 10, bottomLeadingRadius: 10, style: .continuous)
                    .fill(tag.color)
                    .frame(width: 4)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 10))
        .onHover { isHovered = $0 }
        .onTapGesture(count: 2) {
            switch AIToolSettings.preferredLaunchKind(disabled: disabledTools) {
            case .claude?: openClaude()
            case .antigravity?: openAntigravity()
            default: onOpenTerminal()
            }
        }
        .help(project.path)
        .contextMenu {
            if claudeOn { Button("Claude ile aç", action: openClaude) }
            if agyOn { Button("Antigravity ile aç", action: openAntigravity) }
            Button("Terminalde aç", action: onOpenTerminal)
            Divider()
            Button(isPinned ? "Sabitlemeyi kaldır" : "Sabitle", action: onTogglePin)
            Menu("Renk") {
                ForEach(ProjectColor.allCases, id: \.self) { c in
                    Button {
                        onSetColor(c)
                    } label: {
                        Label(c.title, systemImage: tag == c ? "checkmark.circle.fill" : "circle.fill")
                    }
                    .tint(c.color)
                }
                if tag != nil {
                    Divider()
                    Button("Rengi kaldır") { onSetColor(nil) }
                }
            }
            Divider()
            Button("Finder'da göster") { NSWorkspace.shared.activateFileViewerSelecting([project.url]) }
        }
    }

    private var timeText: String {
        if let lastOpened { return "Açıldı " + ProjectScanner.relativeModifiedString(for: lastOpened) }
        return "Düzenlendi " + ProjectScanner.relativeModifiedString(for: project.modifiedAt)
    }

    private var statusLine: some View {
        let (text, color) = status
        return HStack(spacing: 6) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(text).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1)
        }
    }

    private var status: (String, Color) {
        guard let git else { return ("Git yok", Color.secondary.opacity(0.4)) }
        switch git.state {
        case .noCommits: return ("Henüz commit yok", .secondary)
        case .dirty: return ("\(git.changes) değişiklik commit edilmedi", .yellow)
        case .noRemote: return ("Remote yok", .secondary)
        case .unpushed: return ("\(git.unpushed) commit push edilmedi", .orange)
        case .clean: return ("Push edildi", .green)
        }
    }

    private var actions: some View {
        HStack(spacing: 2) {
            if claudeOn { iconButton(help: "Claude ile aç", action: openClaude) { ToolLogoView(tool: .claude, size: 12) } }
            if agyOn { iconButton(help: "Antigravity ile aç", action: openAntigravity) { ToolLogoView(tool: .antigravity, size: 12) } }
            iconButton(help: "Terminalde aç", action: onOpenTerminal) { Image(systemName: "terminal").font(.system(size: 11)) }
        }
    }

    private func iconButton<L: View>(help: String, action: @escaping () -> Void, @ViewBuilder label: () -> L) -> some View {
        Button(action: action) {
            label().frame(width: 22, height: 20).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .help(help)
    }

    private func openClaude() {
        onOpenTool(.claude, project.hasClaudeSession ? .continueSession : .newSession)
    }

    private func openAntigravity() {
        onOpenTool(.antigravity, Launcher.hasPriorAntigravitySession(for: project.path) ? .continueSession : .newSession)
    }
}
