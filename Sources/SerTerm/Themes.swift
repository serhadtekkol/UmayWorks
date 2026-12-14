import AppKit
import SwiftTerm
import SwiftUI

// MARK: - Color Helpers

private extension NSColor {
    convenience init(hex: UInt32) {
        let r = CGFloat((hex >> 16) & 0xFF) / 255.0
        let g = CGFloat((hex >> 8) & 0xFF) / 255.0
        let b = CGFloat(hex & 0xFF) / 255.0
        self.init(srgbRed: r, green: g, blue: b, alpha: 1.0)
    }
}

private extension SwiftTerm.Color {
    convenience init(hex: UInt32) {
        self.init(
            red8: UInt16((hex >> 16) & 0xFF),
            green8: UInt16((hex >> 8) & 0xFF),
            blue8: UInt16(hex & 0xFF)
        )
    }

    var swiftUIColor: SwiftUI.Color {
        SwiftUI.Color(
            red: Double(red) / 65535.0,
            green: Double(green) / 65535.0,
            blue: Double(blue) / 65535.0
        )
    }
}

// MARK: - Appearance

enum AppAppearance: String, CaseIterable, Identifiable, Sendable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .system: return "Sistem"
        case .light: return "Açık"
        case .dark: return "Koyu"
        }
    }

    var nsAppearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    func resolvedIsDark(systemColorScheme: ColorScheme) -> Bool {
        switch self {
        case .system: return systemColorScheme == .dark
        case .light: return false
        case .dark: return true
        }
    }

    @MainActor
    func resolvedIsDarkFromApp() -> Bool {
        switch self {
        case .light:
            return false
        case .dark:
            return true
        case .system:
            let match = NSApp?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua])
            return match != .aqua
        }
    }

    @MainActor
    func applyToApplication() {
        NSApp?.appearance = nsAppearance
    }
}

// MARK: - Theme Models

struct ThemeVariant {
    let background: NSColor
    let foreground: NSColor
    let cursor: NSColor
    let selection: NSColor
    let ansiColors: [SwiftTerm.Color]
    let uiAccent: NSColor
    let chromeBackground: NSColor

    var backgroundColor: SwiftUI.Color {
        SwiftUI.Color(nsColor: background)
    }

    var foregroundColor: SwiftUI.Color {
        SwiftUI.Color(nsColor: foreground)
    }

    var cursorColor: SwiftUI.Color {
        SwiftUI.Color(nsColor: cursor)
    }

    var selectionColor: SwiftUI.Color {
        SwiftUI.Color(nsColor: selection)
    }

    var accentColor: SwiftUI.Color {
        SwiftUI.Color(nsColor: uiAccent)
    }

    var chromeColor: SwiftUI.Color {
        SwiftUI.Color(nsColor: chromeBackground)
    }

    /// Compact representative swatch strip for theme preview cards (ANSI 1–6).
    var previewAnsiSwatches: [SwiftUI.Color] {
        guard ansiColors.count >= 7 else { return [] }
        return (1...6).map { ansiColors[$0].swiftUIColor }
    }
}

struct Theme: Identifiable, Equatable {
    let id: String
    let name: String
    let light: ThemeVariant
    let dark: ThemeVariant

    static func == (lhs: Theme, rhs: Theme) -> Bool {
        lhs.id == rhs.id
    }

    func variant(isDark: Bool) -> ThemeVariant {
        isDark ? dark : light
    }

    static let builtIn: [Theme] = [
        .serTerm,
        .solarized,
        .nord,
        .tokyoNight
    ]

    static func theme(id: String) -> Theme {
        builtIn.first(where: { $0.id == id }) ?? .serTerm
    }

    // MARK: - Built-in Themes

    /// Default SerTerm palette (original v1–v4 palette).
    static let serTerm = Theme(
        id: "serterm",
        name: "UmayWorks",
        light: ThemeVariant(
            background: NSColor(srgbRed: 0.980, green: 0.982, blue: 0.988, alpha: 1.0),
            foreground: NSColor(srgbRed: 0.118, green: 0.133, blue: 0.165, alpha: 1.0),
            cursor: NSColor(srgbRed: 0.145, green: 0.388, blue: 0.922, alpha: 1.0),
            selection: NSColor(srgbRed: 0.824, green: 0.894, blue: 0.996, alpha: 1.0),
            ansiColors: [
                SwiftTerm.Color(hex: 0x24292F),
                SwiftTerm.Color(hex: 0xCF222E),
                SwiftTerm.Color(hex: 0x116329),
                SwiftTerm.Color(hex: 0x9A6700),
                SwiftTerm.Color(hex: 0x0969DA),
                SwiftTerm.Color(hex: 0x8250DF),
                SwiftTerm.Color(hex: 0x1B7C83),
                SwiftTerm.Color(hex: 0x6E7781),
                SwiftTerm.Color(hex: 0x57606A),
                SwiftTerm.Color(hex: 0xE53935),
                SwiftTerm.Color(hex: 0x1A7F37),
                SwiftTerm.Color(hex: 0xBF8700),
                SwiftTerm.Color(hex: 0x218BFF),
                SwiftTerm.Color(hex: 0xA475F9),
                SwiftTerm.Color(hex: 0x3192AA),
                SwiftTerm.Color(hex: 0x8C959F)
            ],
            uiAccent: NSColor(srgbRed: 0.145, green: 0.388, blue: 0.922, alpha: 1.0),
            chromeBackground: NSColor(srgbRed: 0.945, green: 0.950, blue: 0.962, alpha: 1.0)
        ),
        dark: ThemeVariant(
            background: NSColor(srgbRed: 0.067, green: 0.075, blue: 0.094, alpha: 1.0),
            foreground: NSColor(srgbRed: 0.898, green: 0.914, blue: 0.949, alpha: 1.0),
            cursor: NSColor(srgbRed: 0.486, green: 0.659, blue: 0.996, alpha: 1.0),
            selection: NSColor(srgbRed: 0.180, green: 0.239, blue: 0.361, alpha: 1.0),
            ansiColors: [
                SwiftTerm.Color(hex: 0x1E222D),
                SwiftTerm.Color(hex: 0xF7768E),
                SwiftTerm.Color(hex: 0x73DACA),
                SwiftTerm.Color(hex: 0xE0AF68),
                SwiftTerm.Color(hex: 0x7AA2F7),
                SwiftTerm.Color(hex: 0xBB9AF7),
                SwiftTerm.Color(hex: 0x7DCFFF),
                SwiftTerm.Color(hex: 0xC0CAF5),
                SwiftTerm.Color(hex: 0x565F89),
                SwiftTerm.Color(hex: 0xFF899D),
                SwiftTerm.Color(hex: 0x9ECE6A),
                SwiftTerm.Color(hex: 0xF2C97D),
                SwiftTerm.Color(hex: 0x8DB0FF),
                SwiftTerm.Color(hex: 0xCCA8FF),
                SwiftTerm.Color(hex: 0x9CE5FF),
                SwiftTerm.Color(hex: 0xF0F4FF)
            ],
            uiAccent: NSColor(srgbRed: 0.486, green: 0.659, blue: 0.996, alpha: 1.0),
            chromeBackground: NSColor(srgbRed: 0.088, green: 0.096, blue: 0.120, alpha: 1.0)
        )
    )

    /// Ethan Schoonover's official Solarized palette (Light & Dark).
    private static let solarizedAnsiColors: [SwiftTerm.Color] = [
        SwiftTerm.Color(hex: 0x073642), // 0  base02 (black)
        SwiftTerm.Color(hex: 0xDC322F), // 1  red
        SwiftTerm.Color(hex: 0x859900), // 2  green
        SwiftTerm.Color(hex: 0xB58900), // 3  yellow
        SwiftTerm.Color(hex: 0x268BD2), // 4  blue
        SwiftTerm.Color(hex: 0xD33682), // 5  magenta
        SwiftTerm.Color(hex: 0x2AA198), // 6  cyan
        SwiftTerm.Color(hex: 0xEEE8D5), // 7  base2 (white)
        SwiftTerm.Color(hex: 0x002B36), // 8  base03 (bright black)
        SwiftTerm.Color(hex: 0xCB4B16), // 9  orange (bright red)
        SwiftTerm.Color(hex: 0x586E75), // 10 base01 (bright green)
        SwiftTerm.Color(hex: 0x657B83), // 11 base00 (bright yellow)
        SwiftTerm.Color(hex: 0x839496), // 12 base0  (bright blue)
        SwiftTerm.Color(hex: 0x6C71C4), // 13 violet (bright magenta)
        SwiftTerm.Color(hex: 0x93A1A1), // 14 base1  (bright cyan)
        SwiftTerm.Color(hex: 0xFDF6E3)  // 15 base3  (bright white)
    ]

    static let solarized = Theme(
        id: "solarized",
        name: "Solarized",
        light: ThemeVariant(
            background: NSColor(hex: 0xFDF6E3), // base3
            foreground: NSColor(hex: 0x657B83), // base00
            cursor: NSColor(hex: 0x586E75),     // base01
            selection: NSColor(hex: 0xEEE8D5),  // base2
            ansiColors: solarizedAnsiColors,
            uiAccent: NSColor(hex: 0x268BD2),   // blue
            chromeBackground: NSColor(hex: 0xEEE8D5)
        ),
        dark: ThemeVariant(
            background: NSColor(hex: 0x002B36), // base03
            foreground: NSColor(hex: 0x839496), // base0
            cursor: NSColor(hex: 0x93A1A1),     // base1
            selection: NSColor(hex: 0x073642),  // base02
            ansiColors: solarizedAnsiColors,
            uiAccent: NSColor(hex: 0x268BD2),   // blue
            chromeBackground: NSColor(hex: 0x073642)
        )
    )

    /// Arctic Ice Studio's official Nord palette (Polar Night dark & Snow Storm light).
    static let nord = Theme(
        id: "nord",
        name: "Nord",
        light: ThemeVariant(
            background: NSColor(hex: 0xECEFF4), // nord6
            foreground: NSColor(hex: 0x2E3440), // nord0
            cursor: NSColor(hex: 0x5E81AC),     // nord10
            selection: NSColor(hex: 0xD8DEE9),  // nord4
            ansiColors: [
                SwiftTerm.Color(hex: 0x3B4252), // nord1
                SwiftTerm.Color(hex: 0xBF616A), // nord11
                SwiftTerm.Color(hex: 0x698952), // darkened nord14 for light bg contrast
                SwiftTerm.Color(hex: 0x9E7A2F), // darkened nord13 for light bg contrast
                SwiftTerm.Color(hex: 0x5E81AC), // nord10
                SwiftTerm.Color(hex: 0x8E6387), // darkened nord15 for light bg contrast
                SwiftTerm.Color(hex: 0x4E8A98), // darkened nord8 for light bg contrast
                SwiftTerm.Color(hex: 0xD8DEE9), // nord4
                SwiftTerm.Color(hex: 0x4C566A), // nord3
                SwiftTerm.Color(hex: 0xA84952),
                SwiftTerm.Color(hex: 0x7E9F66),
                SwiftTerm.Color(hex: 0xB48B3B),
                SwiftTerm.Color(hex: 0x81A1C1), // nord9
                SwiftTerm.Color(hex: 0xB48EAD), // nord15
                SwiftTerm.Color(hex: 0x5D9695), // darkened nord7
                SwiftTerm.Color(hex: 0x2E3440)  // nord0
            ],
            uiAccent: NSColor(hex: 0x5E81AC),   // nord10
            chromeBackground: NSColor(hex: 0xE5E9F0) // nord5
        ),
        dark: ThemeVariant(
            background: NSColor(hex: 0x2E3440), // nord0
            foreground: NSColor(hex: 0xD8DEE9), // nord4
            cursor: NSColor(hex: 0xD8DEE9),     // nord4
            selection: NSColor(hex: 0x4C566A),  // nord3
            ansiColors: [
                SwiftTerm.Color(hex: 0x3B4252), // 0  nord1
                SwiftTerm.Color(hex: 0xBF616A), // 1  nord11
                SwiftTerm.Color(hex: 0xA3BE8C), // 2  nord14
                SwiftTerm.Color(hex: 0xEBCB8B), // 3  nord13
                SwiftTerm.Color(hex: 0x81A1C1), // 4  nord9
                SwiftTerm.Color(hex: 0xB48EAD), // 5  nord15
                SwiftTerm.Color(hex: 0x88C0D0), // 6  nord8
                SwiftTerm.Color(hex: 0xE5E9F0), // 7  nord5
                SwiftTerm.Color(hex: 0x4C566A), // 8  nord3
                SwiftTerm.Color(hex: 0xBF616A), // 9  nord11
                SwiftTerm.Color(hex: 0xA3BE8C), // 10 nord14
                SwiftTerm.Color(hex: 0xEBCB8B), // 11 nord13
                SwiftTerm.Color(hex: 0x81A1C1), // 12 nord9
                SwiftTerm.Color(hex: 0xB48EAD), // 13 nord15
                SwiftTerm.Color(hex: 0x8FBCBB), // 14 nord7
                SwiftTerm.Color(hex: 0xECEFF4)  // 15 nord6
            ],
            uiAccent: NSColor(hex: 0x88C0D0),   // nord8
            chromeBackground: NSColor(hex: 0x272C36)
        )
    )

    /// Official Tokyo Night (Night dark & Day light) palettes.
    static let tokyoNight = Theme(
        id: "tokyo-night",
        name: "Tokyo Night",
        light: ThemeVariant(
            background: NSColor(hex: 0xE1E2E7),
            foreground: NSColor(hex: 0x3760BF),
            cursor: NSColor(hex: 0x3760BF),
            selection: NSColor(hex: 0xB7C1E3),
            ansiColors: [
                SwiftTerm.Color(hex: 0xB4B5B9),
                SwiftTerm.Color(hex: 0xF52A65),
                SwiftTerm.Color(hex: 0x587539),
                SwiftTerm.Color(hex: 0x8C6C3E),
                SwiftTerm.Color(hex: 0x2E7DE9),
                SwiftTerm.Color(hex: 0x9854F1),
                SwiftTerm.Color(hex: 0x007197),
                SwiftTerm.Color(hex: 0x6172B0),
                SwiftTerm.Color(hex: 0xA1A6C5),
                SwiftTerm.Color(hex: 0xF52A65),
                SwiftTerm.Color(hex: 0x587539),
                SwiftTerm.Color(hex: 0x8C6C3E),
                SwiftTerm.Color(hex: 0x2E7DE9),
                SwiftTerm.Color(hex: 0x9854F1),
                SwiftTerm.Color(hex: 0x007197),
                SwiftTerm.Color(hex: 0x3760BF)
            ],
            uiAccent: NSColor(hex: 0x2E7DE9),
            chromeBackground: NSColor(hex: 0xD5D6DB)
        ),
        dark: ThemeVariant(
            background: NSColor(hex: 0x1A1B26),
            foreground: NSColor(hex: 0xC0CAF5),
            cursor: NSColor(hex: 0xC0CAF5),
            selection: NSColor(hex: 0x283457),
            ansiColors: [
                SwiftTerm.Color(hex: 0x15161E),
                SwiftTerm.Color(hex: 0xF7768E),
                SwiftTerm.Color(hex: 0x9ECE6A),
                SwiftTerm.Color(hex: 0xE0AF68),
                SwiftTerm.Color(hex: 0x7AA2F7),
                SwiftTerm.Color(hex: 0xBB9AF7),
                SwiftTerm.Color(hex: 0x7DCFFF),
                SwiftTerm.Color(hex: 0xA9B1D6),
                SwiftTerm.Color(hex: 0x414868),
                SwiftTerm.Color(hex: 0xF7768E),
                SwiftTerm.Color(hex: 0x9ECE6A),
                SwiftTerm.Color(hex: 0xE0AF68),
                SwiftTerm.Color(hex: 0x7AA2F7),
                SwiftTerm.Color(hex: 0xBB9AF7),
                SwiftTerm.Color(hex: 0x7DCFFF),
                SwiftTerm.Color(hex: 0xC0CAF5)
            ],
            uiAccent: NSColor(hex: 0x7AA2F7),
            chromeBackground: NSColor(hex: 0x16161E)
        )
    )
}

// MARK: - Terminal Fonts

enum TerminalFontConfig {
    static let minSize: Double = 9
    static let maxSize: Double = 28
    static let defaultSize: Double = 13
    static let defaultFamily: String = "SF Mono"

    private static let lock = NSLock()
    private static var cachedMonospacedFamilies: [String]?

    static func clampSize(_ size: Double) -> Double {
        guard size.isFinite else { return defaultSize }
        return min(maxSize, max(minSize, size))
    }

    static func installedMonospacedFamilies() -> [String] {
        lock.lock()
        if let cached = cachedMonospacedFamilies {
            lock.unlock()
            return cached
        }
        lock.unlock()

        let manager = NSFontManager.shared
        let fixedPitchBit = NSFontTraitMask.fixedPitchFontMask.rawValue
        var discovered: [String] = []

        for family in manager.availableFontFamilies {
            guard !family.hasPrefix("."), family != defaultFamily else { continue }
            guard let members = manager.availableMembers(ofFontFamily: family) else { continue }

            let isMonospaced = members.contains { member in
                if member.count >= 4, let traits = member[3] as? UInt {
                    return (traits & fixedPitchBit) != 0
                }
                return false
            }
            if isMonospaced {
                discovered.append(family)
            }
        }

        discovered.sort { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        let result = [defaultFamily] + discovered

        lock.lock()
        cachedMonospacedFamilies = result
        lock.unlock()
        return result
    }

    static func resolveFont(family: String, size: Double) -> NSFont {
        let clamped = CGFloat(clampSize(size))
        let trimmed = family.trimmingCharacters(in: .whitespacesAndNewlines)

        if trimmed.isEmpty || trimmed == defaultFamily {
            return defaultSFMono(size: clamped)
        }

        if let font = NSFontManager.shared.font(
            withFamily: trimmed,
            traits: [],
            weight: 5,
            size: clamped
        ) {
            return font
        }

        if let members = NSFontManager.shared.availableMembers(ofFontFamily: trimmed),
           let firstName = members.first?.first as? String,
           let font = NSFont(name: firstName, size: clamped) {
            return font
        }

        return defaultSFMono(size: clamped)
    }

    private static func defaultSFMono(size: CGFloat) -> NSFont {
        if let sfMono = NSFont(name: "SFMono-Regular", size: size) {
            return sfMono
        }
        let systemMono = NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
        if systemMono.fontName.localizedCaseInsensitiveContains("Mono")
            || systemMono.fontName.localizedCaseInsensitiveContains("SF") {
            return systemMono
        }
        return NSFont(name: "Menlo-Regular", size: size) ?? systemMono
    }
}

// MARK: - Persisted Settings Store

@MainActor
final class SettingsStore: ObservableObject {
    enum Keys {
        static let appearance = "serterm.appearance"
        static let themeID = "serterm.themeID"
        static let fontFamily = "serterm.fontFamily"
        static let fontSize = "serterm.fontSize"
    }

    private let defaults: UserDefaults

    @Published var appearance: AppAppearance {
        didSet {
            defaults.set(appearance.rawValue, forKey: Keys.appearance)
            appearance.applyToApplication()
        }
    }

    @Published var themeID: String {
        didSet {
            defaults.set(themeID, forKey: Keys.themeID)
        }
    }

    @Published var fontFamily: String {
        didSet {
            defaults.set(fontFamily, forKey: Keys.fontFamily)
        }
    }

    @Published var fontSize: Double {
        didSet {
            let clamped = TerminalFontConfig.clampSize(fontSize)
            if clamped != fontSize {
                fontSize = clamped
                return
            }
            defaults.set(clamped, forKey: Keys.fontSize)
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults

        let storedAppearance = defaults.string(forKey: Keys.appearance)
            .flatMap(AppAppearance.init(rawValue:)) ?? .system
        self.appearance = storedAppearance

        let storedThemeID = defaults.string(forKey: Keys.themeID) ?? Theme.serTerm.id
        self.themeID = Theme.theme(id: storedThemeID).id

        let storedFamily = defaults.string(forKey: Keys.fontFamily)
        self.fontFamily = (storedFamily?.isEmpty == false) ? storedFamily! : TerminalFontConfig.defaultFamily

        if defaults.object(forKey: Keys.fontSize) != nil {
            self.fontSize = TerminalFontConfig.clampSize(defaults.double(forKey: Keys.fontSize))
        } else {
            self.fontSize = TerminalFontConfig.defaultSize
        }
    }

    var currentTheme: Theme {
        Theme.theme(id: themeID)
    }

    func currentVariant(isDark: Bool) -> ThemeVariant {
        currentTheme.variant(isDark: isDark)
    }

    var terminalFont: NSFont {
        TerminalFontConfig.resolveFont(family: fontFamily, size: fontSize)
    }

    func applyAppearance() {
        appearance.applyToApplication()
    }

    func increaseFontSize() {
        fontSize = TerminalFontConfig.clampSize(fontSize + 1)
    }

    func decreaseFontSize() {
        fontSize = TerminalFontConfig.clampSize(fontSize - 1)
    }

    func resetFontSize() {
        fontSize = TerminalFontConfig.defaultSize
    }
}

// MARK: - Runtime Tool Logo Loader (CodexBar SVGs)

enum ToolLogoLoader {
    static let defaultResourcesDirectory = URL(
        fileURLWithPath: "/Applications/CodexBar.app/Contents/Resources",
        isDirectory: true
    )

    private static let lock = NSLock()
    private static var cache: [CLITool: NSImage?] = [:]

    static func svgURL(for tool: CLITool, in directory: URL = defaultResourcesDirectory) -> URL {
        directory.appendingPathComponent("ProviderIcon-\(tool.rawValue).svg")
    }

    /// Loads a monochrome SVG logo from `url` and marks it as a template `NSImage`.
    /// Returns `nil` gracefully if the file is missing or unreadable.
    static func loadLogo(at url: URL) -> NSImage? {
        guard FileManager.default.isReadableFile(atPath: url.path) else {
            return nil
        }
        guard let image = NSImage(contentsOf: url),
              image.isValid,
              image.size.width > 0,
              image.size.height > 0 else {
            return nil
        }
        image.isTemplate = true
        return image
    }

    /// Returns the cached monochrome template logo for `tool`, or `nil` if unavailable.
    static func logo(for tool: CLITool) -> NSImage? {
        lock.lock()
        if let entry = cache[tool] {
            lock.unlock()
            return entry
        }
        lock.unlock()

        let loaded = loadLogo(at: svgURL(for: tool))

        lock.lock()
        cache[tool] = loaded
        lock.unlock()
        return loaded
    }
}

struct ToolLogoView: View {
    let tool: CLITool
    let size: CGFloat
    var tint: SwiftUI.Color? = nil
    var fallbackWeight: Font.Weight = .semibold
    var fallbackScale: CGFloat = 0.85

    var body: some View {
        Group {
            if let nsImage = ToolLogoLoader.logo(for: tool) {
                Image(nsImage: nsImage)
                    .renderingMode(.template)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: size, height: size)
            } else {
                Image(systemName: tool.iconName)
                    .font(.system(size: size * fallbackScale, weight: fallbackWeight))
                    .frame(width: size, height: size)
            }
        }
        .modifier(OptionalForegroundStyle(tint: tint))
    }
}

private struct OptionalForegroundStyle: ViewModifier {
    let tint: SwiftUI.Color?

    func body(content: Content) -> some View {
        if let tint {
            content.foregroundStyle(tint)
        } else {
            content
        }
    }
}

/// Which AI tools are shown (usage gauges, launch buttons, menus). Stored as a comma-separated
/// list of *disabled* `CLITool` raw values so new tools default to on.
enum AIToolSettings {
    static let key = "serterm.disabledTools"
    static let all: [CLITool] = [.claude, .antigravity, .codex, .gemini]

    static func isEnabled(_ tool: CLITool, disabled raw: String) -> Bool {
        !raw.split(separator: ",").contains(Substring(tool.rawValue))
    }

    static func setting(_ tool: CLITool, enabled: Bool, in raw: String) -> String {
        var set = Set(raw.split(separator: ",").map(String.init))
        if enabled { set.remove(tool.rawValue) } else { set.insert(tool.rawValue) }
        return set.sorted().joined(separator: ",")
    }

    /// Double-click / default action: Claude, else Antigravity, else nil (plain terminal).
    static func preferredLaunchKind(disabled raw: String) -> SessionKind? {
        if isEnabled(.claude, disabled: raw) { return .claude }
        if isEnabled(.antigravity, disabled: raw) { return .antigravity }
        return nil
    }
}
