import AppKit
import MaclovingKit
import OriaCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, AppActions {
    private var model: AppModel?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let model = AppModel()
        self.model = model
        model.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        model?.shutdown()
    }

    @objc func showSettings(_ sender: Any?) { model?.windows.showSettings() }
    @objc func showHistory(_ sender: Any?) { model?.windows.showHistory() }
    @objc func showAboutOria(_ sender: Any?) { MaclovingAbout.show() }
    @objc func showWelcome(_ sender: Any?) { model?.windows.showOnboarding() }

    /// Right-click menu on the Dock icon.
    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        model?.dockMenu()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // Launching Oria again (e.g. from Finder) opens Settings instead of doing nothing.
        if !flag { model?.windows.showSettings() }
        return true
    }
}
