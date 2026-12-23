import Foundation

/// A per-application override, identified by bundle identifier.
public struct ApplicationRule: Codable, Hashable, Identifiable, Sendable {
    public var bundleIdentifier: String
    public var applicationName: String
    /// Mode to use in this app; nil means "use the default mode".
    public var mode: DictationMode?
    /// When true, the shortcut does nothing in this app.
    public var isExcluded: Bool

    public var id: String { bundleIdentifier }

    public init(bundleIdentifier: String, applicationName: String, mode: DictationMode? = nil, isExcluded: Bool = false) {
        self.bundleIdentifier = bundleIdentifier
        self.applicationName = applicationName
        self.mode = mode
        self.isExcluded = isExcluded
    }
}

public enum ApplicationRules {
    /// Sensible defaults applied when "Adapt to the current app" is on and the user has no rule.
    public static let builtInModes: [String: DictationMode] = [
        "com.apple.mail": .professional,
        "com.microsoft.Outlook": .professional,
        "com.readdle.smartemail-Mac": .professional,
        "com.superhuman.electron": .professional,
        "com.apple.iWork.Pages": .professional,
        "com.microsoft.Word": .professional,
        "com.tinyspeck.slackmacgap": .message,
        "com.apple.MobileSMS": .message,
        "com.microsoft.teams2": .message,
        "com.hnc.Discord": .message,
        "net.whatsapp.WhatsApp": .message,
        "ru.keepcoder.Telegram": .message,
        "com.apple.Notes": .natural,
        "com.apple.dt.Xcode": .developer,
        "com.todesktop.230313mzl4w4u92": .developer,  // Cursor
        "com.microsoft.VSCode": .developer,
        "com.apple.Terminal": .developer,
        "com.googlecode.iterm2": .developer,
        "dev.warp.Warp-Stable": .developer,
        "com.mitchellh.ghostty": .developer,
        "dev.zed.Zed": .developer,
        "com.jetbrains.intellij": .developer,
        "com.anthropic.claudefordesktop": .developer,
    ]

    /// Terminal emulators: text is typed into a shell, where Markdown backticks would run commands.
    public static let terminalBundleIdentifiers: Set<String> = [
        "com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.Warp-Stable", "com.mitchellh.ghostty",
        "net.kovidgoyal.kitty", "io.alacritty", "com.github.wez.wezterm", "co.zeit.hyper",
    ]

    /// Apps where dictation is off by default (password managers).
    public static let builtInExclusions: Set<String> = [
        "com.1password.1password",
        "com.agilebits.onepassword7",
        "com.bitwarden.desktop",
        "com.apple.Passwords",
        "com.apple.keychainaccess",
    ]

    public enum Resolution: Equatable, Sendable {
        case excluded
        case mode(DictationMode, source: Source)

        public enum Source: Equatable, Sendable {
            case userRule, builtIn, defaultMode
        }
    }

    /// Decides whether and how to dictate in the given app.
    public static func resolve(
        bundleIdentifier: String?,
        rules: [ApplicationRule],
        defaultMode: DictationMode,
        adaptToApplication: Bool
    ) -> Resolution {
        guard let bundleIdentifier else { return .mode(defaultMode, source: .defaultMode) }
        if let rule = rules.first(where: { $0.bundleIdentifier == bundleIdentifier }) {
            if rule.isExcluded { return .excluded }
            if let mode = rule.mode { return .mode(mode, source: .userRule) }
            return .mode(defaultMode, source: .defaultMode)
        }
        if builtInExclusions.contains(bundleIdentifier) { return .excluded }
        if adaptToApplication, let mode = builtInModes[bundleIdentifier] {
            return .mode(mode, source: .builtIn)
        }
        return .mode(defaultMode, source: .defaultMode)
    }
}
