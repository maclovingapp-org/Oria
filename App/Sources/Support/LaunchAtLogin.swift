import Observation
import ServiceManagement
import OriaCore

/// Wraps `SMAppService.mainApp`; the system owns the state, so it's read back, never cached.
@MainActor
@Observable
final class LaunchAtLogin {
    private(set) var isEnabled = false
    private(set) var requiresApproval = false
    private(set) var lastError: String?

    /// Doesn't query the system: views hold this in `@State`, whose initial value is rebuilt on
    /// every view init, and the status read is a synchronous call. Views call `refresh()` on appear.
    init() {}

    func refresh() {
        let status = SMAppService.mainApp.status
        if isEnabled != (status == .enabled) { isEnabled = status == .enabled }
        if requiresApproval != (status == .requiresApproval) { requiresApproval = status == .requiresApproval }
    }

    private static let registeredPathKey = "LaunchAtLogin.registeredPath"

    /// macOS records where the app was when "Open at login" was switched on. After Oria is
    /// installed somewhere else (e.g. /Applications replacing a development copy), login would
    /// still open the old copy, so re-register from the current location. Release builds
    /// only: a development build must never take over the login item.
    static func reconcileLocation() {
        #if !DEBUG
            let path = Bundle.main.bundlePath
            guard SMAppService.mainApp.status == .enabled,
                UserDefaults.standard.string(forKey: registeredPathKey) != path
            else { return }
            try? SMAppService.mainApp.unregister()
            do {
                try SMAppService.mainApp.register()
                UserDefaults.standard.set(path, forKey: registeredPathKey)
                OriaLog.logger(.app).info("Login item now opens \(path, privacy: .public)")
            } catch {
                OriaLog.logger(.app).error("Login item re-registration failed: \(error.localizedDescription, privacy: .public)")
            }
        #endif
    }

    func set(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
                UserDefaults.standard.set(Bundle.main.bundlePath, forKey: Self.registeredPathKey)
            } else {
                try SMAppService.mainApp.unregister()
            }
            lastError = nil
        } catch {
            lastError = error.localizedDescription
            OriaLog.logger(.app).error("Launch at login change failed: \(error.localizedDescription, privacy: .public)")
        }
        refresh()
    }

    func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
