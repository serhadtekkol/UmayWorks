# SerTerm — spec

Native macOS terminal app with a project launcher. Must look like a polished commercial product (think Warp / Ghostty / Linear quality), not a student project.

## Constraints (hard)
- Swift Package Manager executable target, SwiftUI + AppKit, macOS 14+. **No Xcode is installed** — only Command Line Tools. Everything must build with `swift build -c release`.
- Terminal emulation: use **SwiftTerm** (https://github.com/migueldeicaza/SwiftTerm, `LocalProcessTerminalView`). Do NOT write a terminal emulator.
- `make-app.sh` script: builds release, assembles `SerTerm.app` (Info.plist, bundle id `com.serhad.serterm`, icon optional) into `./build/`.
- No other third-party dependencies.

## Layout
- Main area: terminal **tabs**. Each tab = one shell session (user's login shell, `-l`, `TERM=xterm-256color`). Cmd+T new tab, Cmd+W close, Cmd+1..9 switch. Tab title = project name or cwd.
- **Right sidebar: Projects panel** (toggle Cmd+B).
  - Lists project folders: every directory at depth 2 under `~/Projeler` (e.g. `~/Projeler/yeniprojeler/serterm`), plus depth-1 dirs that contain `.git` or a manifest. Hidden dirs skipped.
  - Grouped by parent folder, sorted by last modified (newest first). Search field at top filters by name.
  - Each row: project name, small parent label, relative last-modified ("2 gün önce"). On hover, three icon buttons: **Terminal**, **Claude**, **Antigravity**.

## Launch behaviour
- **Terminal** → new tab, shell in that directory.
- **Claude** → small popover/sheet with two choices:
  - "Kaldığı yerden devam et" → new tab in project dir running `claude --continue`. Disabled if no prior Claude session exists for that folder (Claude stores them in `~/.claude/projects/<path with every non-alphanumeric char replaced by '-'>`; compare case-insensitively).
  - "Yeni oturum başlat" → `claude`.
- **Antigravity** → same popover: "Kaldığı yerden devam et" → `agy --continue`, "Yeni oturum başlat" → `agy`.
- Binaries: resolve `claude` and `agy` via the login shell PATH; fall back to `~/.local/bin/claude`, `~/.local/bin/agy`. If missing, show an inline error, don't crash.
- Run commands as: login shell started in the project dir, command executed, and when it exits the shell stays open (e.g. `zsh -l -c '<cmd>; exec zsh -l'`). Quote paths safely — directory names may contain spaces or quotes.
- Tab shows a small badge for Claude / Antigravity sessions.

## Design
- Dark theme default, follows system light/dark. Native window with unified/transparent titlebar, sidebar with vibrancy (NSVisualEffectView / `.background(.ultraThinMaterial)`).
- Terminal font: SF Mono 13 (fallback Menlo), comfortable padding, a tasteful ANSI palette for both dark and light.
- Consistent spacing (8pt grid), SF Symbols, subtle hover states, smooth but quick animations. No default-gray-list look.
- Accessibility: buttons have labels/help tooltips, keyboard navigable sidebar.

## Quality
- Small, readable code split into a few files (App, TerminalTab, ProjectsSidebar, ProjectScanner, Launcher). No speculative abstraction.
- `SerTerm --self-test` runs assert-based checks for: Claude session path encoding, shell-quoting of paths with spaces/quotes, project scanning on a temp dir. Exit 0 on pass. (XCTest may not be available with CLT only.)
- Must actually build: run `swift build -c release`, `./make-app.sh`, and `--self-test` and fix until all pass.
- Short README.md: build, run, shortcuts.

## v2 additions

### Usage panel (right sidebar, above the projects list, collapsible)
Refresh every 60 s and on a manual refresh button; never block the UI (background work). Each provider is one compact card; missing data shows "veri yok" with a reason, never a crash.
- **Antigravity**: run `agy usage` (resolve `agy` like the launcher does). Output is tab-separated lines: `<group>\t<label>\t<NN%>\t<ISO8601 reset>`. Show per group the "Weekly Limit Remaining" and "Five Hour Limit Remaining" as progress bars with percent and relative reset time ("3 sa 12 dk sonra sıfırlanır"). Hide groups whose reset is `1970-01-01T00:00:00Z` and which are 100% (unused).
- **Claude**: no quota API locally. Sum `message.usage` (`input_tokens`, `output_tokens`, `cache_creation_input_tokens`, `cache_read_input_tokens`) from `~/.claude/projects/*/*.jsonl` lines whose `timestamp` is within the last 5 h and last 7 days. Show "Son 5 saat" and "Son 7 gün" token totals (compact: 1.2M), output tokens separately. Label clearly that these are token counts, not limit percentages. Cache per file by mtime so rescans are cheap.
- **Codex**: from `~/.codex/sessions/**/*.jsonl`, take the latest `token_count` event: show `total_token_usage.total_tokens`; if `rate_limits.primary` / `secondary` are non-null objects with `used_percent`, show them as bars (remaining = 100 - used_percent). If `~/.codex` is missing show "kurulu değil".
- Never read or send credentials (`auth.json` etc.). No network calls.

### Tab CLI indicator
- For every tab, poll once per second the foreground process of its PTY (`tcgetpgrp` on the pty master fd → pgid → executable name via `proc_pidpath`/`proc_name`).
- If it is `claude`, `agy` (Antigravity), `codex` or `gemini`, show that tool's icon + short name at the **start** of the tab title; otherwise the normal shell icon. This must work when the user types the command manually, not only when launched from the sidebar. If the binary is a `node` script, inspect argv (`sysctl KERN_PROCARGS2`) for `codex`/`claude`/`gemini`.
- Distinct, tasteful color per tool (Claude orange, Antigravity blue, Codex green, Gemini purple), consistent with the sidebar buttons.

### Self-test additions
- Parsing of a sample `agy usage` output, Claude jsonl summation with a time window, Codex token_count parsing (null and non-null rate_limits).

## v3: real quota via CodexBar (preferred source)
- If `/Applications/CodexBar.app/Contents/Helpers/CodexBarCLI` exists, the usage panel uses it as the primary source: run `CodexBarCLI usage --provider all --json` in the background (timeout 60 s, every 5 min + manual refresh; never on the main thread).
- **Exit code is 1 when any provider fails — still parse stdout.** stdout is a JSON array of entries: `provider` (`claude`, `codex`, `antigravity`, `gemini`, …), `source`, optional `error {message}`, `usage { primary, secondary, tertiary }` where each window is `{usedPercent, windowMinutes, resetsAt (ISO8601)}` or null, and `rateWindowLabels {primary, secondary}`. Sample: `Tests/fixtures/codexbar-usage.json`.
- Show cards for claude, codex, antigravity, gemini only. Label windows by `windowMinutes` (300 → "5 saat", 10080 → "Haftalık"), not by primary/secondary (antigravity reverses them). Bar = remaining (100 - usedPercent), color shifts amber < 30 %, red < 10 %; relative reset time. Entry with `error` → muted card with a short message (e.g. "Giriş yapılmamış").
- **Privacy: never display, log or store `accountEmail` / `identity`** or any other field beyond the ones above.
- Fallback per provider when CodexBar is missing or that provider has no usage: the v2 local sources (`agy usage`, Claude jsonl token counts, Codex session logs). Card shows a small source tag ("CodexBar" / "yerel").
- Self-test: parse the fixture (exit-code-1 case included), window labelling by minutes, error entry handling.

## v4: compact usage panel (replaces v3 card layout)
- Remove every visible source tag ("CodexBar" / "yerel"). Source may appear only inside the tooltip.
- Whole usage panel must fit without scrolling: max ~190 pt tall for 4 providers, including its header. Keep collapse toggle + refresh button in the header.
- One row per provider (~40 pt): left = tool icon in its color + name; right = **two small ring gauges** (~28 pt) side by side, labelled underneath "5 sa" and "Hafta" (by windowMinutes). Ring shows *remaining* % with the number centered (monospaced digits); ring color = tool color, amber < 30 %, red < 10 %. Animate value changes subtly.
- Tooltip on each gauge: "Kalan %NN · <relative reset>".
- Error / not logged in: row at reduced opacity, gauges replaced by a short gray text ("Giriş yapılmamış", "kurulu değil").
- Claude local fallback (no percentages): replace the gauges with compact text "5 sa 1.2M · 7 gün 8.4M token".
- Delete the now-unused card/progress-bar views instead of leaving dead code.

## v5: logos, themes, font size, appearance
### Tool logos in tabs (and sidebar buttons + usage rows)
- Load monochrome logos **at runtime** from `/Applications/CodexBar.app/Contents/Resources/ProviderIcon-{claude,codex,gemini,antigravity}.svg` via `NSImage(contentsOf:)`, mark `isTemplate = true`, tint with the tool color. Cache once. Do NOT copy these files into the repo (trademarks / third-party assets).
- Fallback when missing: current SF Symbol.
- Tab: logo (14 pt) before the tab title whenever the tab's foreground CLI is that tool (existing ProcessInspector logic).
### Themes
- `Theme` = name + light & dark variant; each variant: background, foreground, cursor, selection, 16 ANSI colors, plus UI accent. Built-ins only: **SerTerm** (current palette), **Solarized**, **Nord**, **Tokyo Night** (use the official published palettes). No theme editor, no import.
- Appearance: Sistem / Açık / Koyu. Applies to the window (`NSApp.appearance`) and picks the theme's matching variant; switching is live for all open tabs.
### Font
- Font family picker (installed monospaced fonts, default SF Mono) and size 9–28 (default 13). `⌘+` / `⌘=` bigger, `⌘−` smaller, `⌘0` reset — applies to all tabs live.
### Settings
- Standard Settings window (`⌘,`, SwiftUI `Settings` scene): Görünüm, Tema (with small preview swatches), Yazı tipi, Boyut. Persist with `@AppStorage`/UserDefaults.
### Self-test additions
- Every theme has exactly 16 ANSI colors in both variants; font size clamps to 9–28; logo loader returns nil gracefully for a missing path.

## v6: professional projects panel
Observed problems (screenshot): parent folder repeated under every row although the group header shows it; header "YENIPROJELER" uses non-Turkish uppercasing (should be İ) — show folder name in normal case instead of uppercasing; 69 projects as a flat text list; no project identity; resumable AI sessions invisible.
- **Row** (~44 pt): left = project-type icon (detect by marker files: Package.swift → Swift, package.json → Node/JS, pyproject.toml/requirements.txt → Python, go.mod → Go, Cargo.toml → Rust, *.xcodeproj → Xcode, Dockerfile/compose.yaml → Docker, else folder) in a 22 pt rounded tile. Line 1: name (semibold) + git branch chip if `.git/HEAD` exists (read the file directly, no `git` process; detached → short sha). Line 2: relative time only (drop parent name). Right edge: small tool logos (reuse ToolLogoView, 11 pt, muted) for tools with a resumable session: Claude (existing ~/.claude/projects detection). Hover actions stay as now and replace the right-edge logos while hovered.
- **Pinned** section on top ("Sabitlenenler"), persisted in UserDefaults by path; pin/unpin from context menu and a pin icon on hover.
- **Open in tabs**: projects that have an open tab get a small accent dot and the row is subtly highlighted.
- **Groups collapsible** (chevron, persisted). Groups with > 12 projects start collapsed except the first group. Header: folder name in normal case + count.
- **Context menu**: Terminalde aç, Claude ile devam et / yeni, Antigravity ile devam et / yeni, Sabitle/Sabitlemeyi kaldır, Finder'da göster, VS Code'da aç (only if `code` resolvable or /Applications/Visual Studio Code.app exists), Yolu kopyala.
- **Keyboard**: ↑/↓ moves selection, ↩ opens terminal, ⌘↩ Claude continue, ⌥↩ Antigravity continue. Search also matches branch name.
- **Sidebar width** resizable by dragging its left edge (240–420 pt, default 280, persisted).
- Scanning (type detection, branch) runs off the main thread and is cached by directory mtime.
- Self-test: type detection on temp dirs, .git/HEAD parsing (branch + detached), Turkish-safe header, pin persistence round-trip.
