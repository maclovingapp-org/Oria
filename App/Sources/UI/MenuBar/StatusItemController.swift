import AppKit
import SwiftUI
import OriaCore

/// The menu bar icon and its popover.
@MainActor
final class StatusItemController: NSObject, NSPopoverDelegate {
    private let statusItem: NSStatusItem
    private let popover = NSPopover()
    private let hosting: NSHostingController<MenuPopoverView>
    private let model: AppModel

    init(model: AppModel) {
        self.model = model
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        // The popover must track the SwiftUI content's size; otherwise taller content (a setup
        // banner, the last dictation) overflows the popover and gets clipped at the screen edge.
        hosting = NSHostingController(rootView: MenuPopoverView(model: model))
        hosting.sizingOptions = [.preferredContentSize]
        super.init()

        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self
        popover.contentViewController = hosting
        popover.appearance = NSAppearance(named: .darkAqua)

        if let button = statusItem.button {
            button.target = self
            button.action = #selector(togglePopover(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.setAccessibilityLabel("Oria")
        }
        refresh()
    }

    // MARK: - Icon

    /// Drives the animated icon; frames are drawn only while something is moving.
    private let animator = GlowAnimator()
    private var timer: Timer?
    /// 1 = the resting teardrop, 0 = the live voice line.
    private var restWeight = 1.0
    private var lastFrame: TimeInterval?
    private var stateChangedAt: TimeInterval = 0
    private var lastDescription: String?

    /// Updates the icon for the current dictation / download state.
    func refresh() {
        guard let button = statusItem.button else { return }
        let (state, description) = iconState
        let now = Date().timeIntervalSinceReferenceDate
        if state != animator.state {
            animator.set(state, at: now)
            stateChangedAt = now
        }
        // Only when it changes: each set posts an accessibility notification.
        if description != lastDescription {
            lastDescription = description
            button.toolTip = "Oria — \(description)"
            button.setAccessibilityValue(description)
        }
        drawFrame(at: now)
        updateTimer()
    }

    #if DEBUG
        /// Development only: forces an icon state for visual checks (nil = live state).
        var debugState: GlowState? {
            didSet { refresh() }
        }
    #endif

    /// The line's state for the menu bar. `.hidden` means at rest.
    private var iconState: (GlowState, String) {
        #if DEBUG
            if let debugState { return (debugState, "Preview") }
        #endif
        let dictation = model.dictation
        switch dictation.phase {
        case .preparing, .listening:
            return (.listening, "Listening")
        case .finalizingAudio, .transcribing, .processing, .inserting:
            return (.working, "Writing")
        case .completed:
            return (.success, "Done")
        case .failed(let failure) where !failure.isInformational:
            return (.attention, failure.message)
        default:
            break
        }
        if model.models.isAnyDownloading { return (.working, "Downloading speech model") }
        if !model.permissions.allGranted || !model.isSpeechModelReady { return (.attention, "Setup needed") }
        return (.hidden, "Ready")
    }

    private var isAnimating: Bool {
        guard statusItem.isVisible else { return false }
        let now = Date().timeIntervalSinceReferenceDate
        let state = animator.state
        return state == .listening || state == .working || now - stateChangedAt < 0.8
            || (state == .hidden && restWeight < 0.999) || animator.energy > 0.01
    }

    private func updateTimer() {
        if isAnimating, timer == nil {
            let timer = Timer(timeInterval: 1.0 / 24, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
            // Lets macOS coalesce wakeups with other timers.
            timer.tolerance = 1.0 / 120
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        } else if !isAnimating {
            timer?.invalidate()
            timer = nil
        }
    }

    private func tick() {
        drawFrame(at: Date().timeIntervalSinceReferenceDate)
        updateTimer()
    }

    private func drawFrame(at now: TimeInterval) {
        guard let button = statusItem.button else { return }
        let dt = min(max(now - (lastFrame ?? now), 0), 0.1)
        lastFrame = now
        // Reduce Motion: no scribble; state changes (arc, check, "!") still show.
        var level = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : Double(model.dictation.level)
        #if DEBUG
            if debugState == .listening { level = 0.35 + 0.25 * sin(now * 5) }
        #endif
        animator.advance(level: level, at: now)
        let target = animator.state == .hidden ? 1.0 : 0.0
        restWeight += (target - restWeight) * (1 - exp(-8 * dt))
        if abs(target - restWeight) < 0.002 { restWeight = target }

        let sample = animator.sample(at: now)
        let live = VoiceLineShapes.points(
            phase: animator.phase * 0.8, energy: animator.energy, sample: sample, count: 96, shapes: VoiceLineShapes.simpleScribbles)
        let points = MenuBarIcon.blend(MenuBarIcon.ringUnits(live), MenuBarIcon.restPoints, restWeight)
        let arc: (start: Double, length: Double)? = sample.working > 0.01
            ? ((now * 0.85).truncatingRemainder(dividingBy: 1), 1 - 0.7 * sample.working) : nil
        button.image = MenuBarIcon.image(points: points, arc: arc, dot: sample.attention)
    }

    @objc private func togglePopover(_ sender: NSStatusBarButton) {
        if popover.isShown {
            popover.performClose(sender)
        } else {
            model.permissions.refresh()
            model.models.refresh()
            // Size to the current content before showing so the popover opens fully on screen.
            hosting.view.layoutSubtreeIfNeeded()
            popover.contentSize = hosting.view.fittingSize
            popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    #if DEBUG
        /// Development only: shows the popover without making it key (for visual checks).
        func showPopoverForInspection() {
            guard let button = statusItem.button, !popover.isShown else { return }
            hosting.view.layoutSubtreeIfNeeded()
            popover.contentSize = hosting.view.fittingSize
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        }
    #endif

    func setVisible(_ visible: Bool) {
        statusItem.isVisible = visible
        if !visible { popover.performClose(nil) }
    }

    func closePopover() {
        popover.performClose(nil)
    }
}
