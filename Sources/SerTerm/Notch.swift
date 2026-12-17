import AppKit
import Combine
import SwiftUI

// MARK: - Task status from Claude Code hooks

enum TaskState: Int, Comparable, Sendable {
    case question = 0, working, done, idle
    static func < (a: TaskState, b: TaskState) -> Bool { a.rawValue < b.rawValue }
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
        case "Bash": return "Komut: " + oneLine(input["command"] as? String ?? "")
        case "Grep", "Glob": return "Arıyor: " + oneLine(input["pattern"] as? String ?? "")
        case "WebFetch", "WebSearch": return "Web'de arıyor"
        case "Task", "Agent": return "Alt görev çalıştırıyor"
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
    @Published var expanded = false
    @Published var expandedHeight: CGFloat = 300
    /// Pointer is on the closed notch: it swells slightly before opening.
    @Published var hovering = false
    /// A start/finish announcement shown beside the notch for 5 s, then the pill narrows again.
    @Published private(set) var flash: NotchFlash?
    private var flashUntil = Date.distantPast
    var onQuestion: ((NotchTaskItem) -> Void)?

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
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    var counts: [TaskState: Int] { Dictionary(grouping: items, by: \.state).mapValues(\.count) }

    /// Width of each side of the collapsed pill next to the notch: wide while announcing, narrow while busy.
    var collapsedSide: CGFloat {
        if flash != nil { return 170 }
        return items.contains { $0.state == .question || $0.state == .working } ? 44 : 0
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
    }
}

// MARK: - Views

private enum NotchPalette {
    static let question = Color(red: 1, green: 0.62, blue: 0.18)
    static let working = Color(red: 0.35, green: 0.66, blue: 1)
    static let done = Color(red: 0.31, green: 0.83, blue: 0.53)
    static let muted = Color(white: 0.73)
    static let row = Color(white: 0.07)
}

struct NotchStateIcon: View {
    let state: TaskState
    @ViewState private var spin = false

    var body: some View {
        switch state {
        case .question:
            Circle().fill(NotchPalette.question).frame(width: 9, height: 9)
        case .working:
            Circle().trim(from: 0, to: 0.7)
                .stroke(NotchPalette.working, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .frame(width: 11, height: 11)
                .rotationEffect(.degrees(spin ? 360 : 0))
                .animation(.linear(duration: 1).repeatForever(autoreverses: false), value: spin)
                .onAppear { spin = true }
        case .done:
            Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(NotchPalette.done)
        case .idle:
            Circle().stroke(Color(white: 0.4), lineWidth: 2).frame(width: 8, height: 8)
        }
    }
}

struct NotchExpandedView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var rowsShown = false
    let items: [NotchTaskItem]
    let quotas: [NotchQuota]
    let topInset: CGFloat
    var now = Date()
    let onSelect: (UUID) -> Void

    private func count(_ s: TaskState) -> Int { items.filter { $0.state == s }.count }

    private func elapsed(_ item: NotchTaskItem) -> String {
        let minutes = Int(now.timeIntervalSince(item.since) / 60)
        let text = minutes < 1 ? "şimdi" : minutes < 60 ? "\(minutes) dk" : "\(minutes / 60) sa"
        return item.state == .done && minutes >= 1 ? text + " önce" : text
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(items.isEmpty ? "Görevler" : "Görevler · \(items.count) sekme").font(.system(size: 13, weight: .semibold))
                Spacer()
                chip(count(.question), "soru", NotchPalette.question)
                chip(count(.working), "çalışıyor", NotchPalette.working)
                chip(count(.done), "bitti", NotchPalette.done)
                chip(count(.idle), "boşta", NotchPalette.muted)
            }
            .padding(.horizontal, 6)

            if items.isEmpty {
                Text("Açık Claude ya da Antigravity sekmesi yok")
                    .font(.system(size: 12)).foregroundStyle(NotchPalette.muted)
                    .frame(maxWidth: .infinity).padding(.vertical, 14)
            } else {
                ScrollView {
                    VStack(spacing: 5) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                            row(item)
                                .opacity(rowsShown ? 1 : 0)
                                .offset(y: rowsShown ? 0 : -8)
                                .animation(reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.85).delay(0.05 + 0.04 * Double(index)), value: rowsShown)
                        }
                    }
                }
                .frame(maxHeight: min(CGFloat(items.count) * 57, 460))
                .onAppear { rowsShown = true }
            }

            if !quotas.isEmpty {
                Divider().overlay(Color(white: 0.15))
                Text("Kotalar · kalan").font(.system(size: 13, weight: .semibold)).padding(.horizontal, 6)
                HStack(alignment: .top, spacing: 10) {
                    ForEach(quotas) { quotaCard($0) }
                }
            }
            Text("Bir satıra tıklayınca o sekme açılır")
                .font(.system(size: 11)).foregroundStyle(Color(white: 0.55))
                .frame(maxWidth: .infinity)
        }
        .padding(.top, topInset + 8)
        .padding(.horizontal, 18)
        .padding(.bottom, 14)
        .frame(width: 660)
        .foregroundStyle(Color(white: 0.95))
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder
    private func chip(_ n: Int, _ label: String, _ color: Color) -> some View {
        if n > 0 {
            Text("\(n) \(label)")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(color)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(Capsule().fill(color.opacity(0.16)))
        }
    }

    private func row(_ item: NotchTaskItem) -> some View {
        let isQuestion = item.state == .question
        return Button { onSelect(item.id) } label: {
            HStack(spacing: 12) {
                NotchStateIcon(state: item.state).frame(width: 12)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(item.project).font(.system(size: 13.5, weight: .semibold)).lineLimit(1)
                        Text("Sekme \(item.index) · \(item.tool)").font(.system(size: 11)).foregroundStyle(NotchPalette.muted)
                        if let model = item.model {
                            Text(model)
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(Color(red: 0.91, green: 0.84, blue: 1))
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(RoundedRectangle(cornerRadius: 6).fill(Color(red: 0.17, green: 0.11, blue: 0.24)))
                        }
                    }
                    Text(item.detail)
                        .font(.system(size: 12))
                        .foregroundStyle(isQuestion ? Color(red: 1, green: 0.81, blue: 0.59)
                                         : item.state == .done ? Color(red: 0.62, green: 0.89, blue: 0.73) : NotchPalette.muted)
                        .lineLimit(1).truncationMode(.tail)
                }
                Spacer(minLength: 8)
                if isQuestion {
                    Text("Cevapla")
                        .font(.system(size: 12, weight: .semibold)).foregroundStyle(.black)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 9).fill(NotchPalette.question))
                } else {
                    Text(elapsed(item)).font(.system(size: 12)).monospacedDigit().foregroundStyle(NotchPalette.muted)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 14)
                    .fill(isQuestion ? Color(red: 0.16, green: 0.11, blue: 0.05) : NotchPalette.row)
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(isQuestion ? Color(red: 0.42, green: 0.26, blue: 0.08) : .clear))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(item.project), \(item.detail). Sekmeye git")
    }

    private func quotaCard(_ quota: NotchQuota) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(quota.title).font(.system(size: 12, weight: .semibold))
            ForEach(quota.gauges, id: \.label) { gauge in
                let low = gauge.remaining < 25
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(gauge.label).font(.system(size: 11)).foregroundStyle(NotchPalette.muted)
                        Spacer()
                        Text("%\(Int(gauge.remaining.rounded()))").font(.system(size: 11, weight: .semibold)).monospacedDigit()
                            .foregroundStyle(low ? NotchPalette.question : Color(white: 0.95))
                    }
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color(white: 0.14))
                            Capsule().fill(low ? NotchPalette.question : NotchPalette.working)
                                .frame(width: geo.size.width * max(0, min(1, gauge.remaining / 100)))
                        }
                    }
                    .frame(height: 5)
                }
                .help(gauge.tooltip)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 12).fill(NotchPalette.row))
    }
}

/// The black pill that sits on (or replaces) the notch while collapsed.
struct NotchCollapsedView: View {
    @ObservedObject var model: NotchModel

    var body: some View {
        let counts = model.counts
        let side = model.collapsedSide
        HStack(spacing: 0) {
            if side > 0 {
                HStack(spacing: 7) {
                    if let flash = model.flash {
                        NotchStateIcon(state: flash.item.state)
                        Text(flash.item.project).foregroundStyle(.white).lineLimit(1)
                    } else if (counts[.question] ?? 0) > 0 {
                        NotchStateIcon(state: .question)
                    } else {
                        NotchStateIcon(state: .working)
                    }
                }
                .frame(width: side - 14, alignment: .leading)
                Spacer(minLength: 0)
                Group {
                    if let flash = model.flash {
                        Text(flash.text).foregroundStyle(flash.text == "bitti" ? NotchPalette.done : NotchPalette.working)
                    } else if let q = counts[.question], q > 0 {
                        Text("\(q)").foregroundStyle(NotchPalette.question)
                    } else {
                        Text("\(counts[.working] ?? 0)").foregroundStyle(NotchPalette.working)
                    }
                }
                .lineLimit(1)
                .frame(width: side - 14, alignment: .trailing)
            }
        }
        .font(.system(size: 12, weight: .semibold))
        .monospacedDigit()
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .animation(.easeInOut(duration: 0.3), value: model.flash)
    }
}

struct NotchRootView: View {
    @ObservedObject var model: NotchModel
    @ObservedObject var usage: UsageViewModel
    @AppStorage(AIToolSettings.key) private var disabledTools = ""
    let notch: CGSize
    let onSelect: (UUID) -> Void

    static let expandedWidth: CGFloat = 660

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Ear radius (the concave flare into the menu bar) and bottom corner radius for a state.
    static func radii(expanded: Bool) -> (top: CGFloat, bottom: CGFloat) { expanded ? (14, 26) : (6, 12) }

    /// Size of the black body, ears excluded.
    static func bodySize(model: NotchModel, notch: CGSize) -> CGSize {
        if model.expanded { return CGSize(width: expandedWidth, height: model.expandedHeight) }
        let swell: CGFloat = model.hovering ? 1 : 0
        return CGSize(width: notch.width + 2 * model.collapsedSide + 14 * swell, height: notch.height + 4 * swell)
    }

    var body: some View {
        let expanded = model.expanded
        let size = Self.bodySize(model: model, notch: notch)
        let radii = Self.radii(expanded: expanded)
        let shape = NotchShape(topRadius: radii.top, bottomRadius: radii.bottom)
        // One black shape grows out of the notch; the content blurs/scales in inside it.
        ZStack(alignment: .top) {
            if expanded {
                NotchExpandedView(items: model.items, quotas: Self.quotas(usage: usage, disabled: disabledTools),
                                  topInset: notch.height, onSelect: onSelect)
                    .transition(reduceMotion ? .opacity : .modifier(active: BlurScale(hidden: true), identity: BlurScale(hidden: false)))
            } else {
                NotchCollapsedView(model: model)
                    .frame(width: size.width, height: size.height)
                    .transition(.opacity)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .top)
        .padding(.horizontal, radii.top)
        .background(shape.fill(Color.black))
        .clipShape(shape)
        .shadow(color: .black.opacity(expanded ? 0.4 : 0), radius: 18, y: 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(reduceMotion ? .easeInOut(duration: 0.2)
                   : expanded ? .spring(response: 0.42, dampingFraction: 0.78) : .spring(response: 0.36, dampingFraction: 1),
                   value: expanded)
        .animation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.6), value: model.hovering)
        .animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.85), value: model.collapsedSide)
        .animation(.easeInOut(duration: 0.25), value: model.expandedHeight)
    }

    static func quotas(usage: UsageViewModel, disabled: String) -> [NotchQuota] {
        UsageProvider.allCases.compactMap { provider in
            guard AIToolSettings.isEnabled(provider.cliTool, disabled: disabled) else { return nil }
            let gauges = UsagePanelView.quotaGauges(provider, in: usage.snapshot)
            return gauges.isEmpty ? nil : NotchQuota(id: provider.displayName, title: provider.displayName, gauges: gauges)
        }
    }
}

/// Content entering the open notch: starts blurred, slightly small and transparent.
private struct BlurScale: ViewModifier {
    let hidden: Bool
    func body(content: Content) -> some View {
        content
            .blur(radius: hidden ? 10 : 0)
            .scaleEffect(hidden ? 0.92 : 1, anchor: .top)
            .opacity(hidden ? 0 : 1)
    }
}

/// Notch outline: concave top "ears" that melt into the menu bar, then rounded bottom corners.
/// Both radii animate, so opening also reshapes the corners.
struct NotchShape: Shape {
    var topRadius: CGFloat
    var bottomRadius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(topRadius, bottomRadius) }
        set { topRadius = newValue.first; bottomRadius = newValue.second }
    }

    func path(in r: CGRect) -> Path {
        let t = topRadius, b = min(bottomRadius, (r.height - t) / 2, (r.width - 2 * t) / 2)
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: r.minX + t, y: r.minY + t), control: CGPoint(x: r.minX + t, y: r.minY))
        p.addLine(to: CGPoint(x: r.minX + t, y: r.maxY - b))
        p.addQuadCurve(to: CGPoint(x: r.minX + t + b, y: r.maxY), control: CGPoint(x: r.minX + t, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - t - b, y: r.maxY))
        p.addQuadCurve(to: CGPoint(x: r.maxX - t, y: r.maxY - b), control: CGPoint(x: r.maxX - t, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - t, y: r.minY + t))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY), control: CGPoint(x: r.maxX - t, y: r.minY))
        p.closeSubpath()
        return p
    }
}

// MARK: - Panel

/// Transparent panel pinned to the top centre of the notched screen (or the main screen). It stays large
/// and click-through; SwiftUI animates the black shape inside it, so opening never "jumps".
@MainActor
final class NotchController {
    private let panel: NSPanel
    private let host: NSHostingView<NotchRootView>
    private let model: NotchModel
    private let usage: UsageViewModel
    private var mouseTimer: Timer?
    private var holdUntil = Date.distantPast
    private var observers: [AnyCancellable] = []
    private var geometry: (screen: NSScreen, notch: CGSize)
    private static let windowWidth: CGFloat = NotchRootView.expandedWidth + 80
    private static let shadowRoom: CGFloat = 30

    init(model: NotchModel, usage: UsageViewModel, onSelect: @escaping (UUID) -> Void) {
        self.model = model
        self.usage = usage
        geometry = Self.measure()
        panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 2)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.isReleasedWhenClosed = false
        panel.ignoresMouseEvents = true
        let weakModel = WeakBox(model)
        host = NSHostingView(rootView: NotchRootView(
            model: model, usage: usage, notch: geometry.notch,
            onSelect: { id in
                weakModel.value?.expanded = false
                onSelect(id)
            }
        ))
        host.sizingOptions = []
        panel.contentView = host

        model.onQuestion = { [weak self] item in self?.announce(item) }
        model.$expanded.removeDuplicates().sink { [weak self] expanded in
            self?.panel.ignoresMouseEvents = !expanded
        }.store(in: &observers)
        model.$items.sink { [weak self] _ in
            DispatchQueue.main.async { if self?.model.expanded == true { self?.prepareExpanded() } }
        }.store(in: &observers)
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .sink { [weak self] _ in self?.screensChanged() }.store(in: &observers)

        // shortcut: 10 Hz poll of the mouse position (works while another app is active), switch to a tracking area if it ever shows in CPU profiles.
        mouseTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.trackMouse() }
        }
        placeWindow(height: geometry.notch.height + Self.shadowRoom)
        panel.orderFrontRegardless()
    }

    /// Notch size from the screen's auxiliary areas; a 200 pt pill under the menu bar elsewhere.
    private static func measure() -> (NSScreen, CGSize) {
        let screen = NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main ?? NSScreen.screens[0]
        if screen.safeAreaInsets.top > 0, let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            return (screen, CGSize(width: right.minX - left.maxX, height: screen.safeAreaInsets.top))
        }
        let menuBar = max(24, screen.frame.maxY - screen.visibleFrame.maxY)
        return (screen, CGSize(width: 200, height: menuBar))
    }

    private func screensChanged() {
        geometry = Self.measure()
        host.rootView = NotchRootView(model: model, usage: usage, notch: geometry.notch, onSelect: host.rootView.onSelect)
        placeWindow(height: max(panel.frame.height, geometry.notch.height + Self.shadowRoom))
    }

    private func placeWindow(height: CGFloat) {
        let frame = geometry.screen.frame
        let target = NSRect(x: frame.midX - Self.windowWidth / 2, y: frame.maxY - height, width: Self.windowWidth, height: height)
        if target != panel.frame { panel.setFrame(target, display: true) }
    }

    /// Measures the open panel and makes the (transparent) window tall enough before the shape grows.
    private func prepareExpanded() {
        let view = NotchExpandedView(items: model.items, quotas: NotchRootView.quotas(usage: usage, disabled: UserDefaults.standard.string(forKey: AIToolSettings.key) ?? ""),
                                     topInset: geometry.notch.height, onSelect: { _ in })
        let measured = NSHostingView(rootView: view).fittingSize.height
        let height = min(max(measured, geometry.notch.height + 60), geometry.screen.frame.height * 0.85)
        if abs(model.expandedHeight - height) > 0.5 { model.expandedHeight = height }
        placeWindow(height: max(panel.frame.height, height + Self.shadowRoom))
    }

    private func expand() {
        guard !model.expanded else { return }
        prepareExpanded()
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        model.expanded = true
    }

    /// The black shape's current rectangle on screen (the window around it is click-through padding).
    private var visibleRect: NSRect {
        let frame = geometry.screen.frame
        let body = NotchRootView.bodySize(model: model, notch: geometry.notch)
        let width = body.width + 2 * NotchRootView.radii(expanded: model.expanded).top
        return NSRect(x: frame.midX - width / 2, y: frame.maxY - body.height, width: width, height: body.height)
    }

    private var hoverStart: Date?
    private var leftAt: Date?

    private func trackMouse() {
        let point = NSEvent.mouseLocation
        let now = Date()
        if model.expanded {
            if visibleRect.insetBy(dx: -10, dy: -10).contains(point) {
                leftAt = nil
            } else {
                // A short grace period so brushing past the edge doesn't snap it shut.
                leftAt = leftAt ?? now
                if now.timeIntervalSince(leftAt!) > 0.3 && now > holdUntil {
                    model.expanded = false
                    model.hovering = false
                    leftAt = nil
                }
            }
        } else if visibleRect.insetBy(dx: -4, dy: -4).contains(point) {
            // The cursor's top row sits on the screen edge, which `contains` alone treats as outside.
            if !model.hovering {
                model.hovering = true
                hoverStart = now
            } else if now.timeIntervalSince(hoverStart ?? now) >= 0.15 {
                expand()
            }
        } else if model.hovering {
            model.hovering = false
        }
    }

    /// A new question opens the panel for a few seconds, unless that tab is already in front.
    private func announce(_ item: NotchTaskItem) {
        if NSApp.isActive, let store = AppDelegate.sharedTabStore, !store.showDashboard, store.selectedTabID == item.id { return }
        NSSound(named: "Glass")?.play()
        holdUntil = Date().addingTimeInterval(6)
        expand()
    }
}

private final class WeakBox<T: AnyObject> {
    weak var value: T?
    init(_ value: T) { self.value = value }
}
