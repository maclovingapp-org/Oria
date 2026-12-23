import AppKit
import OriaCore

/// The minimum Oria needs to know about where the user is dictating.
struct ApplicationContext: Equatable {
    var applicationName: String?
    var bundleIdentifier: String?
    var processIdentifier: pid_t?

    /// Read once at the start of a dictation — never polled.
    static func frontmost() -> ApplicationContext {
        let app = NSWorkspace.shared.frontmostApplication
        return ApplicationContext(
            applicationName: app?.localizedName,
            bundleIdentifier: app?.bundleIdentifier,
            processIdentifier: app?.processIdentifier
        )
    }

    var displayName: String { applicationName ?? bundleIdentifier ?? "this app" }
}
