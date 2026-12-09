# UmayWorks

Native macOS terminal application with a built-in project launcher for `~/Projeler`, built with SwiftUI, AppKit, and [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm).

## Requirements

- macOS 14+
- Xcode Command Line Tools (no full Xcode required)

## Build & Package

```bash
# Release build
swift build -c release

# Run self-test checks
.build/release/SerTerm --self-test

# Assemble ./build/UmayWorks.app
./make-app.sh
```

## Run

```bash
open ./build/UmayWorks.app
```

Or run the release binary directly:

```bash
.build/release/SerTerm
```

## Shortcuts

| Shortcut | Action |
| --- | --- |
| `⌘T` | New terminal tab |
| `⌘W` | Close active tab (closes window on last tab) |
| `⌘1` – `⌘9` | Switch to tab 1–9 |
| `⌘⇧[` / `⌘⇧]` | Previous / Next tab |
| `⌘B` | Toggle Projects sidebar |
| `⌘⇧F` | Focus project search |
| `⌘⇧R` | Refresh project list |
| `⌘,` | Open Settings (appearance, theme, font) |
| `⌘+` / `⌘=` | Increase terminal font size |
| `⌘−` | Decrease terminal font size |
| `⌘0` | Reset terminal font size (13 pt) |
| `↑` / `↓` / `↩` | Navigate Projects sidebar & open Terminal |
