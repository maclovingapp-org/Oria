import AppKit
import SwiftUI

/// Creates and reuses Oria's few windows. Oria is a menu bar app, so it becomes a regular
/// (Dock-visible) app only while one of these windows is open.
@MainActor
final class WindowCoordinator: NSObject, NSWindowDelegate {
    private unowned let model: AppModel
    private var settingsController: SettingsWindowController?
    /// The page Settings was showing when it closed, so reopening returns there.
    private var lastSettingsTab: SettingsTab = .general
    private var windows: [Kind: NSWindow] = [:]

    enum Kind: Hashable {
        case history, debug
    }

    init(model: AppModel) {
        self.model = model
    }

    func showSettings(tab: SettingsTab? = nil) {
        if settingsController == nil {
            settingsController = SettingsWindowController(model: model)
            settingsController?.window?.delegate = self
            settingsController?.select(lastSettingsTab)
        }
        if let tab { settingsController?.select(tab) }
        present(settingsController?.window)
    }

    func showOnboarding() {
        OriaOnboarding.show(model: model)
    }

    func showHistory() {
        present(historyWindow())
    }

    private func historyWindow() -> NSWindow {
        let window = window(for: .history, title: "Oria History", size: NSSize(width: 760, height: 520), resizable: true) {
            HistoryView(model: self.model)
        }
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.styleMask.insert(.fullSizeContentView)
        window.backgroundColor = .black
        window.isMovableByWindowBackground = true
        return window
    }

    func showDebug() {
        #if DEBUG
            let window = window(for: .debug, title: "Oria Debug", size: NSSize(width: 520, height: 560), resizable: true) {
                DebugPanelView(model: self.model)
            }
            present(window)
        #endif
    }

    #if DEBUG
        /// Development only: shows a window without activating Oria (keyboard focus stays in
        /// the user's app), for visual checks. Returns its window number.
        @discardableResult
        func showForInspection(settingsTab tab: SettingsTab?) -> Int {
            let target: NSWindow?
            if let tab {
                if settingsController == nil {
                    settingsController = SettingsWindowController(model: model)
                    settingsController?.window?.delegate = self
                }
                settingsController?.select(tab)
                target = settingsController?.window
            } else {
                target = nil
            }
            target?.center()
            target?.orderFrontRegardless()
            return target?.windowNumber ?? 0
        }

        func showHistoryForInspection() {
            let window = historyWindow()
            window.center()
            window.orderFrontRegardless()
        }

        func hideInspectionWindows() {
            windows[.history]?.orderOut(nil)
            settingsController?.window?.orderOut(nil)
            orbLab?.orderOut(nil)
        }

        private var orbLab: NSWindow?

        /// Development only: a large droplet on the theme background, optionally frozen at
        /// `time` so frames can be compared. Returns its window number.
        @discardableResult
        func showOrbLab(time: Double?, level: Double) -> Int {
            orbLab?.close()
            let view = OrbLabView(time: time, level: level)
            let window = NSWindow(contentViewController: NSHostingController(rootView: view))
            window.styleMask = [.borderless]
            window.setContentSize(NSSize(width: 360, height: 360))
            window.isReleasedWhenClosed = false
            window.center()
            window.orderFrontRegardless()
            orbLab = window
            return window.windowNumber
        }
    #endif

    func close(_ kind: Kind) {
        windows[kind]?.close()
    }

    // MARK: - Helpers

    private func window<Content: View>(
        for kind: Kind, title: String, size: NSSize, resizable: Bool, @ViewBuilder content: () -> Content
    ) -> NSWindow {
        if let existing = windows[kind] { return existing }
        var style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable]
        if resizable { style.insert(.resizable) }
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: style, backing: .buffered, defer: false)
        window.title = title
        window.isReleasedWhenClosed = false
        window.contentViewController = NSHostingController(rootView: content())
        window.setContentSize(size)
        window.delegate = self
        window.center()
        if resizable { window.setFrameAutosaveName("Oria.\(kind)") }
        windows[kind] = window
        return window
    }

    var hasVisibleWindows: Bool {
        windows.values.contains { $0.isVisible } || (settingsController?.window?.isVisible ?? false)
    }

    private func present(_ window: NSWindow?) {
        guard let window else { return }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSWindow else { return }
        if let kind = windows.first(where: { $0.value === closing })?.key {
            windows[kind] = nil
        }
        // Release Settings (its view tree, observation and animations) rather than keeping it
        // alive hidden; it is rebuilt in a few milliseconds when reopened. Deferred so AppKit
        // finishes closing the window first.
        let closedSettings = settingsController.flatMap { closing === $0.window ? $0 : nil }
        if let closedSettings { lastSettingsTab = closedSettings.navigation.selection }
        // Return to menu-bar-only once no Oria window remains.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if let closedSettings, self.settingsController === closedSettings, closedSettings.window?.isVisible != true {
                self.settingsController = nil
            }
            // Return to menu-bar-only when the Dock icon is turned off.
            if !self.hasVisibleWindows { self.model.applyIconVisibility() }
        }
    }
}
