import AVFoundation
import AppKit
import ApplicationServices
import Observation
import OriaCore

enum PermissionState: Equatable {
    case granted
    case denied
    case notDetermined
}

/// Tracks microphone and Accessibility permission without nagging.
///
/// Accessibility has no change callback; Oria listens for the system's accessibility
/// distributed notification and re-checks when the app becomes active. Polling only runs
/// while a permission screen is on screen (`beginWatching`).
@MainActor
@Observable
final class PermissionsMonitor {
    private(set) var microphone: PermissionState = .notDetermined
    private(set) var accessibility: PermissionState = .notDetermined

    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var watchers = 0
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored private let logger = OriaLog.logger(.permissions)

    init() {
        refresh()
        let center = NotificationCenter.default
        observers.append(
            center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            })
        observers.append(
            DistributedNotificationCenter.default().addObserver(
                forName: NSNotification.Name("com.apple.accessibility.api"), object: nil, queue: .main
            ) { [weak self] _ in
                // The trust database updates shortly after the notification.
                Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(300))
                    self?.refresh()
                }
            })
    }

    var allGranted: Bool { microphone == .granted && accessibility == .granted }

    func refresh() {
        let newMicrophone: PermissionState
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: newMicrophone = .granted
        case .notDetermined: newMicrophone = .notDetermined
        default: newMicrophone = .denied
        }
        let newAccessibility: PermissionState = AXIsProcessTrusted() ? .granted : .denied
        let changed = newMicrophone != microphone || newAccessibility != accessibility
        // Assign only on change: this runs on every dictation start and app activation, and
        // each assignment invalidates every view that observes permissions.
        if newMicrophone != microphone { microphone = newMicrophone }
        if newAccessibility != accessibility { accessibility = newAccessibility }
        if changed {
            logger.info("Permissions: microphone=\(String(describing: newMicrophone), privacy: .public) accessibility=\(String(describing: newAccessibility), privacy: .public)")
            onChange?()
        }
    }

    func requestMicrophone() async {
        if microphone == .notDetermined {
            _ = await AVCaptureDevice.requestAccess(for: .audio)
            refresh()
        } else if microphone == .denied {
            openSystemSettings(.microphone)
        }
    }

    /// Shows the system prompt (first time) which adds Oria to the Accessibility list.
    func requestAccessibility() {
        // "AXTrustedCheckOptionPrompt" is the value of kAXTrustedCheckOptionPrompt.
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        if !AXIsProcessTrustedWithOptions(options) {
            openSystemSettings(.accessibility)
        }
        refresh()
    }

    enum SettingsPane {
        case microphone, accessibility

        var url: URL {
            switch self {
            case .microphone: URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!
            case .accessibility: URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
            }
        }
    }

    func openSystemSettings(_ pane: SettingsPane) {
        NSWorkspace.shared.open(pane.url)
    }

    /// Polls once a second while at least one permission UI is visible.
    func beginWatching() {
        watchers += 1
        guard pollTask == nil else { return }
        pollTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                self?.refresh()
            }
        }
    }

    func endWatching() {
        watchers = max(0, watchers - 1)
        if watchers == 0 {
            pollTask?.cancel()
            pollTask = nil
        }
    }
}
