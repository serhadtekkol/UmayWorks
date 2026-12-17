import Foundation

/// Publishes tab status for umbar, which draws the notch (contract v1: umbar `docs/umayworks-bridge.md`).
///
/// Writes `~/Library/Application Support/UmayWorks/notch.json` when its content changes, and at least
/// every 5 s as a heartbeat (umbar treats a file older than 15 s as "UmayWorks not running").
/// Removed on quit by `remove()`.
@MainActor
final class NotchBridge {
    struct Gauge: Codable, Equatable {
        let label: String
        /// Share left, 0…1.
        let remaining: Double
        let tooltip: String
    }

    struct Quota: Codable, Equatable {
        let title: String
        let gauges: [Gauge]
    }

    struct Item: Codable, Equatable {
        let id: UUID
        let index: Int
        let project: String
        let tool: String
        let model: String?
        let state: String
        let detail: String
        let since: Date
    }

    struct Flash: Codable, Equatable {
        let id: UUID
        let text: String
    }

    /// Everything except `updatedAt`, so a heartbeat alone never counts as a change.
    struct Content: Equatable {
        var items: [Item]
        var flash: Flash?
        var quotas: [Quota]
    }

    private struct Payload: Encodable {
        let version = 1
        let pid: Int32
        let updatedAt: Date
        let items: [Item]
        let flash: Flash?
        let quotas: [Quota]
    }

    private let url = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/UmayWorks/notch.json")

    private let model: NotchModel
    private let usage: UsageViewModel
    private var last: Content?
    private var lastWrite = Date.distantPast

    init(model: NotchModel, usage: UsageViewModel) {
        self.model = model
        self.usage = usage
        // Rides the model's 1 s refresh instead of a second timer.
        model.onRefresh = { [weak self] in self?.publish() }
    }

    func publish(now: Date = Date()) {
        let disabled = UserDefaults.standard.string(forKey: AIToolSettings.key) ?? ""
        let content = Self.content(items: model.items, flash: model.flash, quotas: Self.quotas(usage: usage, disabled: disabled))
        guard content != last || now.timeIntervalSince(lastWrite) >= 5 else { return }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let tmp = url.appendingPathExtension("tmp")
            try Self.encode(content, pid: getpid(), now: now).write(to: tmp)
            // POSIX rename replaces the target atomically; FileManager.moveItem refuses an existing file.
            guard rename(tmp.path, url.path) == 0 else { return }
            last = content
            lastWrite = now
        } catch {
            // Retried on the next 1 s tick; umbar shows "not running" if this keeps failing.
        }
    }

    func remove() {
        try? FileManager.default.removeItem(at: url)
    }

    nonisolated static func content(items: [NotchTaskItem], flash: NotchFlash?, quotas: [NotchQuota]) -> Content {
        Content(
            items: items.map {
                Item(id: $0.id, index: $0.index, project: $0.project, tool: $0.tool, model: $0.model,
                     state: $0.state.name, detail: $0.detail, since: $0.since)
            },
            flash: flash.map { Flash(id: $0.item.id, text: $0.text) },
            quotas: quotas.map { quota in
                // QuotaGauge.remaining is a percent (0…100); the contract wants a share.
                Quota(title: quota.title, gauges: quota.gauges.map {
                    Gauge(label: $0.label, remaining: max(0, min(1, $0.remaining / 100)), tooltip: $0.tooltip)
                })
            }
        )
    }

    nonisolated static func encode(_ content: Content, pid: Int32, now: Date) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(Payload(pid: pid, updatedAt: now, items: content.items, flash: content.flash, quotas: content.quotas))
    }

    /// Quota gauges per enabled provider; tools switched off in Settings are left out.
    static func quotas(usage: UsageViewModel, disabled: String) -> [NotchQuota] {
        UsageProvider.allCases.compactMap { provider in
            guard AIToolSettings.isEnabled(provider.cliTool, disabled: disabled) else { return nil }
            let gauges = UsagePanelView.quotaGauges(provider, in: usage.snapshot)
            return gauges.isEmpty ? nil : NotchQuota(id: provider.displayName, title: provider.displayName, gauges: gauges)
        }
    }


    /// `umayworks://tab/<UUID>` → that UUID; nil for any other form (umbar opens a tab with it).
    nonisolated static func tabID(from url: URL) -> UUID? {
        guard url.scheme?.lowercased() == "umayworks", url.host?.lowercased() == "tab",
              url.query == nil, url.fragment == nil, url.user == nil, url.password == nil, url.port == nil
        else { return nil }
        let parts = url.path.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, parts[0].isEmpty else { return nil }
        return UUID(uuidString: String(parts[1]))
    }
}
