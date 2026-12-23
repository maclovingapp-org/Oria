import AppKit
import SwiftUI
import OriaCore

/// A small non-activating floating pill at the bottom of the active screen.
///
/// It never takes focus, ignores the mouse, and is ordered out (not just hidden) when idle
/// so it costs nothing while Oria isn't dictating.
@MainActor
final class RecordingIndicatorController {
    private let panel: NSPanel
    private let dictation: DictationController
    private let settings: SettingsStore
    private var hideWorkItem: DispatchWorkItem?

    init(dictation: DictationController, settings: SettingsStore) {
        self.dictation = dictation
        self.settings = settings
        panel = NSPanel(
            // Room for the pill, its shadow and long partial transcripts.
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 150),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true)
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.setAccessibilityElement(true)
        panel.setAccessibilityRole(.popover)
        panel.setAccessibilityLabel("Oria dictation status")

        let hosting = NSHostingView(rootView: RecordingPillView(dictation: dictation))
        hosting.sizingOptions = []
        hosting.frame = panel.contentView?.bounds ?? .zero
        hosting.autoresizingMask = [.width, .height]
        panel.contentView = hosting
    }

    /// Updates visibility for the current phase/notice.
    func update() {
        let visible = shouldShow
        if visible {
            hideWorkItem?.cancel()
            hideWorkItem = nil
            if !panel.isVisible {
                position()
                panel.alphaValue = 1
                panel.orderFrontRegardless()
            }
        } else if panel.isVisible, hideWorkItem == nil {
            // Let the pill's own fade finish before removing the window.
            let item = DispatchWorkItem { [weak self] in
                self?.panel.orderOut(nil)
                self?.hideWorkItem = nil
            }
            hideWorkItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: item)
        }
    }

    private var shouldShow: Bool {
        if dictation.notice != nil { return true }
        guard settings.settings.showFloatingIndicator else { return false }
        switch dictation.phase {
        case .preparing, .listening, .finalizingAudio, .transcribing, .processing, .inserting, .completed:
            return true
        case .idle, .cancelled, .failed:
            return false
        }
    }

    #if DEBUG
        /// Development only: render the HUD far off-screen (for captures that don't disturb the user).
        static var debugOffscreen = false

        /// Development only: draws the panel's current frame to a PNG.
        func debugCapture(to url: URL) {
            guard let view = panel.contentView,
                let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)
            else { return }
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: url)
        }
    #endif

    private func position() {
        #if DEBUG
            if Self.debugOffscreen {
                panel.setFrameOrigin(NSPoint(x: -20_000, y: -20_000))
                return
            }
        #endif
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }
        let size = panel.frame.size
        let origin = NSPoint(x: visible.midX - size.width / 2, y: visible.minY + 4)
        panel.setFrameOrigin(origin)
    }
}
