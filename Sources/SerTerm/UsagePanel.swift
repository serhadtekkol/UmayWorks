import SwiftUI

struct UsagePanelView: View {
    @ObservedObject var viewModel: UsageViewModel

    @Environment(\.colorScheme) private var colorScheme
    @ViewState private var isExpanded: Bool = true
    @AppStorage(AIToolSettings.key) private var disabledTools = ""

    private func on(_ tool: CLITool) -> Bool { AIToolSettings.isEnabled(tool, disabled: disabledTools) }

    private var isDark: Bool {
        colorScheme == .dark
    }

    var body: some View {
        VStack(spacing: 0) {
            headerRow
                .padding(.horizontal, 12)
                .padding(.top, 6)
                .padding(.bottom, isExpanded ? 2 : 6)

            if isExpanded {
                VStack(spacing: 1) {
                    if on(.claude) { claudeRow }
                    if on(.codex) { codexRow }
                    if on(.antigravity) { antigravityRow }
                    if on(.gemini) { geminiRow }
                }
                .padding(.horizontal, 6)
                .padding(.bottom, 4)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    // MARK: - Header

    private var headerRow: some View {
        HStack(spacing: 6) {
            Button {
                withAnimation(.easeOut(duration: 0.16)) {
                    isExpanded.toggle()
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.tertiary)
                        .frame(width: 12)

                    Text("Kullanım")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(isExpanded ? "Kullanım panelini daralt" : "Kullanım panelini genişlet")
            .accessibilityLabel(isExpanded ? "Kullanım panelini daralt" : "Kullanım panelini genişlet")

            Spacer()

            if viewModel.isRefreshing {
                ProgressView()
                    .controlSize(.mini)
                    .scaleEffect(0.7)
                    .frame(width: 16, height: 16)
            }

            Button {
                viewModel.refresh(invalidatePathCache: true)
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(SubtleIconButtonStyle())
            .disabled(viewModel.isRefreshing)
            .help("Kullanım verilerini yenile")
            .accessibilityLabel("Kullanım verilerini yenile")
        }
        .frame(height: 22)
    }

    // MARK: - Provider Rows

    private var claudeRow: some View {
        let state = viewModel.snapshot.claude
        let title = UsageProvider.claude.displayName
        let tint = SessionBadgeStyle.claudeColor

        let content: UsageRowContent
        let isMuted: Bool
        let rowTooltip: String

        switch state {
        case .loading:
            content = .loading
            isMuted = false
            rowTooltip = "\(title) · Yükleniyor"

        case .codexBar(let windows):
            let gauges = Self.gauges(from: windows)
            if gauges.isEmpty {
                content = .status("veri yok")
                isMuted = true
                rowTooltip = Self.formatRowTooltip(title: title, detail: "veri yok", source: state.sourceTag)
            } else {
                content = .gauges(gauges)
                isMuted = false
                rowTooltip = Self.formatRowTooltip(title: title, detail: nil, source: state.sourceTag)
            }

        case .codexBarError(let message):
            content = .status(message)
            isMuted = true
            rowTooltip = Self.formatRowTooltip(title: title, detail: message, source: state.sourceTag)

        case .local(let data):
            let h5Total = UsageFormatter.compactTokenCount(data.last5Hours.totalTokens)
            let d7Total = UsageFormatter.compactTokenCount(data.last7Days.totalTokens)
            let h5Out = UsageFormatter.compactTokenCount(data.last5Hours.outputTokens)
            let d7Out = UsageFormatter.compactTokenCount(data.last7Days.outputTokens)
            content = .compactText("5 sa \(h5Total) · 7 gün \(d7Total) token")
            isMuted = false
            rowTooltip = "\(title) · 5 sa: \(h5Total) (\(h5Out) çıktı) · 7 gün: \(d7Total) (\(d7Out) çıktı) · Yerel token sayımı (limit % değil)"

        case .unavailable(let reason, _):
            content = .status(reason.isEmpty ? "veri yok" : reason)
            isMuted = true
            rowTooltip = Self.formatRowTooltip(title: title, detail: reason, source: state.sourceTag)

        case .notInstalled:
            content = .status("kurulu değil")
            isMuted = true
            rowTooltip = Self.formatRowTooltip(title: title, detail: "kurulu değil", source: state.sourceTag)
        }

        return UsageProviderRow(
            title: title,
            tool: .claude,
            tint: tint,
            content: content,
            isMuted: isMuted,
            rowTooltip: rowTooltip,
            isDark: isDark
        )
    }

    private var codexRow: some View {
        let state = viewModel.snapshot.codex
        let title = UsageProvider.codex.displayName
        let tint = SessionBadgeStyle.codexColor

        let content: UsageRowContent
        let isMuted: Bool
        let rowTooltip: String

        switch state {
        case .loading:
            content = .loading
            isMuted = false
            rowTooltip = "\(title) · Yükleniyor"

        case .codexBar(let windows):
            let gauges = Self.gauges(from: windows)
            if gauges.isEmpty {
                content = .status("veri yok")
                isMuted = true
                rowTooltip = Self.formatRowTooltip(title: title, detail: "veri yok", source: state.sourceTag)
            } else {
                content = .gauges(gauges)
                isMuted = false
                rowTooltip = Self.formatRowTooltip(title: title, detail: nil, source: state.sourceTag)
            }

        case .codexBarError(let message):
            content = .status(message)
            isMuted = true
            rowTooltip = Self.formatRowTooltip(title: title, detail: message, source: state.sourceTag)

        case .local(let data):
            let gauges = Self.gauges(from: data)
            let tokenDetail = data.totalTokens.map { "Son oturum: \(UsageFormatter.compactTokenCount($0)) token" }
            if !gauges.isEmpty {
                content = .gauges(gauges)
                isMuted = false
                rowTooltip = Self.formatRowTooltip(title: title, detail: tokenDetail, source: state.sourceTag)
            } else if let totalTokens = data.totalTokens {
                content = .compactText("\(UsageFormatter.compactTokenCount(totalTokens)) token")
                isMuted = false
                rowTooltip = Self.formatRowTooltip(title: title, detail: tokenDetail, source: state.sourceTag)
            } else {
                content = .status("veri yok")
                isMuted = true
                rowTooltip = Self.formatRowTooltip(title: title, detail: "veri yok", source: state.sourceTag)
            }

        case .unavailable(let reason, _):
            content = .status(reason.isEmpty ? "veri yok" : reason)
            isMuted = true
            rowTooltip = Self.formatRowTooltip(title: title, detail: reason, source: state.sourceTag)

        case .notInstalled:
            content = .status("kurulu değil")
            isMuted = true
            rowTooltip = Self.formatRowTooltip(title: title, detail: "kurulu değil", source: state.sourceTag)
        }

        return UsageProviderRow(
            title: title,
            tool: .codex,
            tint: tint,
            content: content,
            isMuted: isMuted,
            rowTooltip: rowTooltip,
            isDark: isDark
        )
    }

    private var antigravityRow: some View {
        let state = viewModel.snapshot.antigravity
        let title = UsageProvider.antigravity.displayName
        let tint = SessionBadgeStyle.antigravityColor

        let content: UsageRowContent
        let isMuted: Bool
        let rowTooltip: String

        switch state {
        case .loading:
            content = .loading
            isMuted = false
            rowTooltip = "\(title) · Yükleniyor"

        case .codexBar(let windows):
            let gauges = Self.gauges(from: windows)
            if gauges.isEmpty {
                content = .status("veri yok")
                isMuted = true
                rowTooltip = Self.formatRowTooltip(title: title, detail: "veri yok", source: state.sourceTag)
            } else {
                content = .gauges(gauges)
                isMuted = false
                rowTooltip = Self.formatRowTooltip(title: title, detail: nil, source: state.sourceTag)
            }

        case .codexBarError(let message):
            content = .status(message)
            isMuted = true
            rowTooltip = Self.formatRowTooltip(title: title, detail: message, source: state.sourceTag)

        case .local(let groups):
            let gauges = Self.gauges(from: groups)
            if gauges.isEmpty {
                content = .status("aktif kullanım yok")
                isMuted = true
                rowTooltip = Self.formatRowTooltip(title: title, detail: "Aktif limit kullanımı yok", source: state.sourceTag)
            } else {
                content = .gauges(gauges)
                isMuted = false
                rowTooltip = Self.formatRowTooltip(title: title, detail: groups.map(\.name).joined(separator: ", "), source: state.sourceTag)
            }

        case .unavailable(let reason, _):
            content = .status(reason.isEmpty ? "veri yok" : reason)
            isMuted = true
            rowTooltip = Self.formatRowTooltip(title: title, detail: reason, source: state.sourceTag)

        case .notInstalled:
            content = .status("kurulu değil")
            isMuted = true
            rowTooltip = Self.formatRowTooltip(title: title, detail: "kurulu değil", source: state.sourceTag)
        }

        return UsageProviderRow(
            title: title,
            tool: .antigravity,
            tint: tint,
            content: content,
            isMuted: isMuted,
            rowTooltip: rowTooltip,
            isDark: isDark
        )
    }

    private var geminiRow: some View {
        let state = viewModel.snapshot.gemini
        let title = UsageProvider.gemini.displayName
        let tint = SessionBadgeStyle.geminiColor

        let content: UsageRowContent
        let isMuted: Bool
        let rowTooltip: String

        switch state {
        case .loading:
            content = .loading
            isMuted = false
            rowTooltip = "\(title) · Yükleniyor"

        case .codexBar(let windows):
            let gauges = Self.gauges(from: windows)
            if gauges.isEmpty {
                content = .status("veri yok")
                isMuted = true
                rowTooltip = Self.formatRowTooltip(title: title, detail: "veri yok", source: state.sourceTag)
            } else {
                content = .gauges(gauges)
                isMuted = false
                rowTooltip = Self.formatRowTooltip(title: title, detail: nil, source: state.sourceTag)
            }

        case .codexBarError(let message):
            content = .status(message)
            isMuted = true
            rowTooltip = Self.formatRowTooltip(title: title, detail: message, source: state.sourceTag)

        case .local:
            content = .status("veri yok")
            isMuted = true
            rowTooltip = Self.formatRowTooltip(title: title, detail: "veri yok", source: state.sourceTag)

        case .unavailable(let reason, _):
            content = .status(reason.isEmpty ? "veri yok" : reason)
            isMuted = true
            rowTooltip = Self.formatRowTooltip(title: title, detail: reason, source: state.sourceTag)

        case .notInstalled:
            content = .status("kurulu değil")
            isMuted = true
            rowTooltip = Self.formatRowTooltip(title: title, detail: "kurulu değil", source: state.sourceTag)
        }

        return UsageProviderRow(
            title: title,
            tool: .gemini,
            tint: tint,
            content: content,
            isMuted: isMuted,
            rowTooltip: rowTooltip,
            isDark: isDark
        )
    }

    // MARK: - Notch quota gauges

    struct QuotaGauge: Equatable {
        let label: String
        let remaining: Double
        let tooltip: String
    }

    /// Percent-left gauges published to umbar via notch.json; empty when the provider has no percent data.
    static func quotaGauges(_ provider: UsageProvider, in snapshot: UsageSnapshot) -> [QuotaGauge] {
        let items: [UsageGaugeItem]
        switch provider {
        case .claude:
            if case .codexBar(let w) = snapshot.claude { items = gauges(from: w) } else { items = [] }
        case .codex:
            switch snapshot.codex {
            case .codexBar(let w): items = gauges(from: w)
            case .local(let data): items = gauges(from: data)
            default: items = []
            }
        case .antigravity:
            switch snapshot.antigravity {
            case .codexBar(let w): items = gauges(from: w)
            case .local(let groups): items = gauges(from: groups)
            default: items = []
            }
        case .gemini:
            if case .codexBar(let w) = snapshot.gemini { items = gauges(from: w) } else { items = [] }
        }
        return items.map { QuotaGauge(label: $0.shortLabel == "5 sa" ? "5 saat" : $0.shortLabel == "Hafta" ? "Haftalık" : $0.shortLabel,
                                      remaining: $0.clampedPercent, tooltip: $0.tooltip) }
    }

    // MARK: - Gauge Mapping Helpers

    private static func gauges(from windows: [CodexBarRateWindow]) -> [UsageGaugeItem] {
        let sorted = windows.sorted { lhs, rhs in
            let lMin = lhs.windowMinutes ?? Int.max
            let rMin = rhs.windowMinutes ?? Int.max
            if lMin != rMin {
                return lMin < rMin
            }
            return slotOrder(lhs.slot) < slotOrder(rhs.slot)
        }
        return sorted.prefix(2).map { window in
            UsageGaugeItem(
                id: window.id,
                shortLabel: compactWindowLabel(
                    windowMinutes: window.windowMinutes,
                    rateWindowLabel: window.rateWindowLabel,
                    slot: window.slot
                ),
                percentRemaining: window.remainingPercent,
                resetDate: window.resetDate
            )
        }
    }

    private static func gauges(from data: CodexUsageData) -> [UsageGaugeItem] {
        var entries: [(slot: CodexBarWindowSlot, limit: CodexRateLimit)] = []
        if let primary = data.primaryRateLimit {
            entries.append((.primary, primary))
        }
        if let secondary = data.secondaryRateLimit {
            entries.append((.secondary, secondary))
        }
        entries.sort { lhs, rhs in
            let lMin = lhs.limit.windowMinutes ?? Int.max
            let rMin = rhs.limit.windowMinutes ?? Int.max
            if lMin != rMin {
                return lMin < rMin
            }
            return slotOrder(lhs.slot) < slotOrder(rhs.slot)
        }
        return entries.prefix(2).map { entry in
            UsageGaugeItem(
                id: "codex-\(entry.slot.rawValue)-\(entry.limit.windowMinutes ?? -1)",
                shortLabel: compactWindowLabel(
                    windowMinutes: entry.limit.windowMinutes,
                    rateWindowLabel: nil,
                    slot: entry.slot
                ),
                percentRemaining: entry.limit.remainingPercent,
                resetDate: entry.limit.resetDate
            )
        }
    }

    /// "5 sa" and "Hafta" gauges like Claude/Codex; each shows the tighter model group, hover lists every group.
    private static func gauges(from groups: [AntigravityGroupUsage]) -> [UsageGaugeItem] {
        let windows: [(id: String, label: String, title: String, pick: (AntigravityGroupUsage) -> AntigravityLimitMetric?)] = [
            ("5h", "5 sa", "5 saat", { $0.fiveHour }),
            ("week", "Hafta", "Haftalık", { $0.weekly }),
        ]
        return windows.compactMap { window in
            let rows = groups.compactMap { group in window.pick(group).map { (group.name, $0) } }
            guard let tightest = rows.min(by: { $0.1.percentRemaining < $1.1.percentRemaining })?.1 else { return nil }
            let lines = rows.map { name, metric in
                let reset = metric.resetDate.flatMap { UsageFormatter.relativeResetString(for: $0) }
                return "\(name): %\(metric.percentRemaining) kalan" + (reset.map { " · \($0)" } ?? "")
            }
            return UsageGaugeItem(
                id: "agy-\(window.id)",
                shortLabel: window.label,
                percentRemaining: Double(tightest.percentRemaining),
                resetDate: tightest.resetDate,
                detail: ([window.title] + lines).joined(separator: "\n")
            )
        }
    }

    private static func compactWindowLabel(
        windowMinutes: Int?,
        rateWindowLabel: String?,
        slot: CodexBarWindowSlot
    ) -> String {
        if let minutes = windowMinutes, minutes > 0 {
            switch minutes {
            case 300:
                return "5 sa"
            case 10_080:
                return "Hafta"
            default:
                if minutes >= 1440 && minutes % 1440 == 0 {
                    return "\(minutes / 1440) gün"
                }
                if minutes >= 60 && minutes % 60 == 0 {
                    return "\(minutes / 60) sa"
                }
                return "\(minutes) dk"
            }
        }
        if let label = rateWindowLabel?.trimmingCharacters(in: .whitespacesAndNewlines), !label.isEmpty {
            let lower = label.lowercased()
            if lower.contains("week") || lower.contains("hafta") {
                return "Hafta"
            }
            if lower.contains("5") || lower.contains("session") {
                return "5 sa"
            }
            return label
        }
        switch slot {
        case .primary:
            return "5 sa"
        case .secondary:
            return "Hafta"
        case .tertiary:
            return "Diğer"
        }
    }

    private static func slotOrder(_ slot: CodexBarWindowSlot) -> Int {
        switch slot {
        case .primary: return 0
        case .secondary: return 1
        case .tertiary: return 2
        }
    }

    private static func formatRowTooltip(title: String, detail: String?, source: String?) -> String {
        var parts = [title]
        if let detail, !detail.isEmpty {
            parts.append(detail)
        }
        if let source, !source.isEmpty {
            parts.append("Kaynak: \(source)")
        }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Compact Row & Ring Gauge

private struct UsageGaugeItem: Identifiable, Equatable {
    let id: String
    let shortLabel: String
    let percentRemaining: Double
    let resetDate: Date?
    var detail: String? = nil

    var clampedPercent: Double {
        max(0, min(100, percentRemaining))
    }

    var roundedPercent: Int {
        max(0, min(100, Int(clampedPercent.rounded())))
    }

    var tooltip: String {
        if let detail { return detail }
        if let resetText = resetDate.flatMap({ UsageFormatter.relativeResetString(for: $0) }) {
            return "Kalan %\(roundedPercent) · \(resetText)"
        }
        return "Kalan %\(roundedPercent)"
    }
}

private enum UsageRowContent {
    case gauges([UsageGaugeItem])
    case compactText(String)
    case status(String)
    case loading
}

private struct UsageProviderRow: View {
    let title: String
    let tool: CLITool
    let tint: Color
    let content: UsageRowContent
    let isMuted: Bool
    let rowTooltip: String
    let isDark: Bool

    @ViewState private var isHovered: Bool = false

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 7) {
                ToolLogoView(tool: tool, size: 12, tint: tint)
                    .frame(width: 20, height: 20)
                    .background(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(tint.opacity(isDark ? 0.16 : 0.12))
                    )

                Text(title)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            }
            .help(rowTooltip)

            Spacer(minLength: 4)

            trailingContent
        }
        .padding(.horizontal, 6)
        .frame(height: 38)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.primary.opacity(isHovered ? (isDark ? 0.05 : 0.04) : 0))
        )
        .opacity(isMuted ? 0.56 : 1.0)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) {
                isHovered = hovering
            }
        }
    }

    @ViewBuilder
    private var trailingContent: some View {
        switch content {
        case .gauges(let items):
            HStack(spacing: 8) {
                ForEach(items) { item in
                    UsageRingGauge(
                        item: item,
                        tint: tint,
                        isDark: isDark
                    )
                }
            }

        case .compactText(let text):
            Text(text)
                .font(.system(size: 10, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .help(rowTooltip)

        case .status(let message):
            Text(message)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .help(rowTooltip)

        case .loading:
            Text("Yükleniyor...")
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
                .help(rowTooltip)
        }
    }
}

private struct UsageRingGauge: View {
    let item: UsageGaugeItem
    let tint: Color
    let isDark: Bool
    @ViewState private var isHovering = false

    private var clampedFraction: Double {
        item.clampedPercent / 100.0
    }

    private var level: UsageBarLevel {
        UsageBarLevel.level(forRemainingPercent: item.clampedPercent)
    }

    private var ringColor: Color {
        switch level {
        case .critical:
            return Color(red: 0.94, green: 0.36, blue: 0.36)
        case .warning:
            return Color(red: 0.92, green: 0.63, blue: 0.24)
        case .normal:
            return tint
        }
    }

    var body: some View {
        VStack(spacing: 0.5) {
            ZStack {
                Circle()
                    .stroke(
                        Color.primary.opacity(isDark ? 0.13 : 0.11),
                        lineWidth: 2.5
                    )
                    .padding(1.25)

                Circle()
                    .trim(from: 0, to: clampedFraction)
                    .stroke(
                        ringColor,
                        style: StrokeStyle(lineWidth: 2.5, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
                    .padding(1.25)
                    .opacity(clampedFraction > 0 ? 1 : 0)
                    .animation(.easeOut(duration: 0.3), value: clampedFraction)

                Text("\(item.roundedPercent)")
                    .font(.system(size: item.roundedPercent == 100 ? 8.5 : 9, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(level == .normal ? .primary : ringColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .contentTransition(.numericText())
                    .animation(.easeOut(duration: 0.25), value: item.roundedPercent)
            }
            .frame(width: 27, height: 27)

            Text(item.shortLabel)
                .font(.system(size: 8.5, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(width: 34)
        .contentShape(Rectangle())
        // Native .help tooltips are delayed/unreliable here; show reset info immediately on hover.
        .onHover { isHovering = $0 }
        .popover(isPresented: $isHovering, arrowEdge: .bottom) {
            Text(item.tooltip)
                .font(.system(size: 11, weight: .medium))
                .monospacedDigit()
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(item.shortLabel): \(item.tooltip)")
    }
}
