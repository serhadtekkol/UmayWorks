import Combine
import Foundation

// MARK: - Task status from Claude Code hooks

enum TaskState: Int, Comparable, Sendable {
    case question = 0, working, done, idle
    static func < (a: TaskState, b: TaskState) -> Bool { a.rawValue < b.rawValue }
    /// Wire name in notch.json ("question", "working", "done", "idle").
    var name: String { "\(self)" }
}

struct HookStatus: Equatable, Sendable {
    var state: TaskState
    var detail: String
    var model: String?
}

/// Claude tabs started by UmayWorks get per-launch hooks (`claude --settings`) that copy each hook
/// payload to `$UMAYWORKS_STATUS_FILE`. The user's own `~/.claude/settings.json` is never touched.
enum TaskStatusHooks {
    static let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("umayworks-status")

    static func statusFile(for id: UUID) -> String {
        directory.appendingPathComponent("\(id.uuidString).json").path
    }

    static let settingsJSON: String = {
        // tmp + mv: the app never reads a half-written payload.
        let command = #"f="$UMAYWORKS_STATUS_FILE"; if [ -n "$f" ]; then cat > "$f.tmp" && mv -f "$f.tmp" "$f"; else cat > /dev/null; fi"#
        let hook: [[String: Any]] = [["hooks": [["type": "command", "command": command]]]]
        let settings: [String: Any] = ["hooks": [
            "UserPromptSubmit": hook, "PreToolUse": hook, "Notification": hook, "Stop": hook,
        ]]
        let data = (try? JSONSerialization.data(withJSONObject: settings, options: [.sortedKeys])) ?? Data()
        return String(data: data, encoding: .utf8) ?? "{}"
    }()

    /// Turns one hook payload into a status line; nil when the event changes nothing.
    static func parse(_ data: Data) -> HookStatus? {
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let event = json["hook_event_name"] as? String else { return nil }
        let model = (json["model"] as? String).map(prettyModel)
        switch event {
        case "UserPromptSubmit":
            return HookStatus(state: .working, detail: "Düşünüyor…", model: model)
        case "PreToolUse":
            let tool = json["tool_name"] as? String ?? ""
            let input = json["tool_input"] as? [String: Any] ?? [:]
            if tool == "AskUserQuestion" {
                let first = (input["questions"] as? [[String: Any]])?.first
                let text = first?["question"] as? String ?? "Bir sorusu var"
                return HookStatus(state: .question, detail: "Soru: " + oneLine(text), model: model)
            }
            if tool == "ExitPlanMode" {
                return HookStatus(state: .question, detail: "Soru: Planı onaylıyor musun?", model: model)
            }
            return HookStatus(state: .working, detail: activity(tool: tool, input: input), model: model)
        case "Notification":
            // idle_prompt only means "waiting for your next message", not a question.
            let message = json["message"] as? String ?? "Onay bekliyor"
            if (json["notification_type"] as? String) == "idle_prompt" || message.lowercased().contains("waiting for your input") { return nil }
            return HookStatus(state: .question, detail: "Soru: " + oneLine(message), model: model)
        case "Stop":
            let last = json["last_assistant_message"] as? String ?? ""
            return HookStatus(state: .done, detail: last.isEmpty ? "Bitti" : "Bitti: " + oneLine(last), model: model)
        default:
            return nil
        }
    }

    static func activity(tool: String, input: [String: Any]) -> String {
        let file = (input["file_path"] as? String ?? input["notebook_path"] as? String)
            .map { URL(fileURLWithPath: $0).lastPathComponent }
        switch tool {
        case "Edit", "Write", "MultiEdit", "NotebookEdit": return "Düzenliyor: " + (file ?? "dosya")
        case "Read": return "Okuyor: " + (file ?? "dosya")
        // Claude sends a short human description with most commands; show that, not the raw command.
        case "Bash":
            if let description = input["description"] as? String, !description.isEmpty { return oneLine(description) }
            return "Komut: " + oneLine(input["command"] as? String ?? "")
        case "Grep", "Glob": return "Arıyor: " + oneLine(input["pattern"] as? String ?? "")
        case "WebFetch", "WebSearch": return "Web'de arıyor"
        case "Task", "Agent":
            if let description = input["description"] as? String, !description.isEmpty { return "Alt görev: " + oneLine(description) }
            return "Alt görev çalıştırıyor"
        default: return tool.isEmpty ? "Çalışıyor" : "Araç: " + tool
        }
    }

    /// "claude-opus-5-5" → "Opus 5.5", "claude-sonnet-4-5-20250929" → "Sonnet 4.5".
    static func prettyModel(_ id: String) -> String {
        let parts = id.split(separator: "-").map(String.init).filter { $0 != "claude" && $0.count < 8 && $0 != "latest" }
        guard let name = parts.first(where: { Int($0) == nil }) else { return id }
        let numbers = parts.filter { Int($0) != nil }.prefix(2)
        return ([name.prefix(1).uppercased() + name.dropFirst()] + [numbers.joined(separator: ".")])
            .filter { !$0.isEmpty }.joined(separator: " ")
    }

    private static func oneLine(_ text: String) -> String {
        let line = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        return trimmed.count > 90 ? String(trimmed.prefix(90)) + "…" : trimmed
    }
}

/// Last time the tab's process printed anything; written on SwiftTerm's I/O thread.
final class OutputClock: @unchecked Sendable {
    private let lock = NSLock()
    private var last = Date()
    func touch() { lock.lock(); last = Date(); lock.unlock() }
    var lastOutput: Date { lock.lock(); defer { lock.unlock() }; return last }
}

// MARK: - Model

struct NotchTaskItem: Identifiable, Equatable {
    let id: UUID
    let index: Int
    let project: String
    let tool: String
    let model: String?
    let state: TaskState
    let detail: String
    let since: Date
}

struct NotchFlash: Equatable {
    let item: NotchTaskItem
    let text: String
}

struct NotchQuota: Identifiable, Equatable {
    let id: String
    let title: String
    let gauges: [UsagePanelView.QuotaGauge]
}

@MainActor
final class NotchModel: ObservableObject {
    @Published private(set) var items: [NotchTaskItem] = []
    /// A start/finish announcement, kept for 5 s.
    @Published private(set) var flash: NotchFlash?
    private var flashUntil = Date.distantPast
    var onQuestion: ((NotchTaskItem) -> Void)?
    /// Called after every refresh (1 s), changed or not.
    var onRefresh: (() -> Void)?

    private struct Cache {
        var mtime: Date?
        var hook: HookStatus?
        var since = Date()
        var fallbackWorking: Bool?
        var lastState: TaskState?
    }
    private var cache: [UUID: Cache] = [:]
    private weak var tabStore: TabStore?
    private var timer: Timer?

    init(tabStore: TabStore?) {
        self.tabStore = tabStore
        // Not wiped at launch: a second UmayWorks copy may be using it. Files are per-tab UUID, so stale ones are inert.
        try? FileManager.default.createDirectory(at: TaskStatusHooks.directory, withIntermediateDirectories: true)
        // .common: keeps refreshing (and the notch.json heartbeat) while a menu is open or a window resizes.
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func refresh() {
        guard let tabs = tabStore?.tabs else { return }
        let now = Date()
        var next: [NotchTaskItem] = []
        var seen = Set<UUID>()
        for (offset, tab) in tabs.enumerated() {
            guard let tool = tab.activeCLITool else { continue }
            seen.insert(tab.id)
            var entry = cache[tab.id] ?? Cache()
            var announcement: String?
            let path = TaskStatusHooks.statusFile(for: tab.id)
            let mtime = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
            if let mtime, mtime != entry.mtime, let data = FileManager.default.contents(atPath: path) {
                entry.mtime = mtime
                if let status = TaskStatusHooks.parse(data) {
                    if status.state != entry.hook?.state {
                        entry.since = mtime
                        // Only hook events announce; output-activity guesses flip too often.
                        if status.state == .working { announcement = "başladı" }
                        if status.state == .done && entry.hook?.state == .working { announcement = "bitti" }
                    }
                    entry.hook = HookStatus(state: status.state, detail: status.detail, model: status.model ?? entry.hook?.model)
                }
            }
            let quiet = now.timeIntervalSince(tab.outputClock.lastOutput)
            var state: TaskState
            var detail: String
            var since = entry.since
            if var hook = entry.hook {
                // Esc interrupts a turn without a Stop hook; a silent "working" tab is really waiting.
                if hook.state == .working && quiet > 15 { hook = HookStatus(state: .idle, detail: "Bekliyor", model: hook.model) }
                state = hook.state
                detail = hook.detail
            } else if tool == .claude {
                // Claude without a hook event yet (just reopened, or typed by hand): output activity
                // showed a spinner on an idle session, so only hooks may say "working".
                state = .idle
                detail = "Bekliyor"
            } else {
                // No hooks (Antigravity, or claude typed by hand): output activity is all we know.
                let working = quiet < 3
                if working != entry.fallbackWorking { entry.fallbackWorking = working; entry.since = now; since = now }
                state = working ? .working : .idle
                detail = working ? "Çalışıyor" : "Bekliyor"
            }
            let item = NotchTaskItem(
                id: tab.id, index: offset + 1, project: tab.title, tool: tool.displayName,
                model: entry.hook?.model, state: state, detail: detail, since: since
            )
            if state == .question && entry.lastState != .question { onQuestion?(item) }
            if let announcement {
                flash = NotchFlash(item: item, text: announcement)
                flashUntil = now.addingTimeInterval(5)
            }
            entry.lastState = state
            cache[tab.id] = entry
            next.append(item)
        }
        cache = cache.filter { seen.contains($0.key) }
        if flash != nil && now > flashUntil { flash = nil }
        next.sort { ($0.state, $0.index) < ($1.state, $1.index) }
        if next != items { items = next }
        onRefresh?()
    }
}
