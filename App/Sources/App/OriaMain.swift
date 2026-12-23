import AppKit
import OriaCore

@main
@MainActor
enum OriaMain {
    /// Retained for the lifetime of the process (NSApplication.delegate is weak).
    private static var delegate: AppDelegate?

    static func main() {
        // Carry over data saved under the app's previous bundle ID and name before anything reads it.
        copyPreferencesFromEarlierBundleID()
        LegacyMigration.run()
        OriaFonts.register()
        let app = NSApplication.shared
        let delegate = AppDelegate()
        self.delegate = delegate
        app.delegate = delegate
        // Decide Dock presence before the app finishes launching so the icon never flashes.
        let showDockIcon = SettingsPersistence().load().showDockIcon
        app.setActivationPolicy(showDockIcon ? .regular : .accessory)
        app.mainMenu = MainMenu.make()
        app.run()
    }

    /// Builds before 1.0.0 used the bundle ID `com.oria.app`, so their preferences sit in that domain.
    /// Copies them once, and only while this domain has no settings of its own.
    private static func copyPreferencesFromEarlierBundleID() {
        let defaults = UserDefaults.standard
        guard defaults.data(forKey: SettingsPersistence.key) == nil,
            let earlier = defaults.persistentDomain(forName: "com.oria.app")
        else { return }
        for (key, value) in earlier where defaults.object(forKey: key) == nil {
            defaults.set(value, forKey: key)
        }
    }
}
