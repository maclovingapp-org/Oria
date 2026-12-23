import AppKit
import MaclovingKit
import Observation
import Sparkle

/// Updates from Macloving (Sparkle through MaclovingKit): the app's feed on macloving.app, signed with
/// `SUPublicEDKey`, plus an opt-in beta channel. Oria is free there, so there is no sign-in or licence.
@MainActor
@Observable
final class UpdateController {
    @ObservationIgnored let macloving = Macloving(appSlug: "oria")

    var updates: MaclovingUpdates { macloving.updates }

    /// False while a check is already running.
    var canCheckForUpdates: Bool { updates.canCheckForUpdates }

    var automaticallyChecksForUpdates: Bool {
        get { updates.controller.updater.automaticallyChecksForUpdates }
        set { updates.controller.updater.automaticallyChecksForUpdates = newValue }
    }

    func checkForUpdates() {
        updates.checkForUpdates()
    }

    func reportProblem() {
        NSWorkspace.shared.open(macloving.baseURL.appendingPathComponent("support"))
    }
}
