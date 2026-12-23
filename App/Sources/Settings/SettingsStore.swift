import Foundation
import Observation
import OriaCore

/// Observable, persisted user preferences.
@MainActor
@Observable
final class SettingsStore {
    var settings: OriaSettings {
        didSet {
            guard settings != oldValue else { return }
            persistence.save(settings)
            for observer in observers { observer(oldValue, settings) }
        }
    }

    @ObservationIgnored private let persistence: SettingsPersistence
    @ObservationIgnored private var observers: [(OriaSettings, OriaSettings) -> Void] = []

    init(persistence: SettingsPersistence = SettingsPersistence()) {
        self.persistence = persistence
        self.settings = persistence.load()
    }

    /// Registers a callback for every change: `(old, new)`.
    func observe(_ observer: @escaping (OriaSettings, OriaSettings) -> Void) {
        observers.append(observer)
    }

    func resetToDefaults() {
        var fresh = OriaSettings()
        fresh.hasCompletedOnboarding = settings.hasCompletedOnboarding
        settings = fresh
    }
}
