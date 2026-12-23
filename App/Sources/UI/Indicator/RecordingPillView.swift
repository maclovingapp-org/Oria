import SwiftUI
import OriaCore

/// The floating dictation HUD: a black capsule with a hairline edge and Oria's voice line.
///
/// Listening: the line rests as a circle and scribbles as you speak.
/// Working: it spins as an arc; the label pulses.
/// Done: it draws a checkmark, then the capsule fades away.
/// Problems: it stands as an exclamation mark beside the message.
struct RecordingPillView: View {
    let dictation: DictationController
    @State private var animator = GlowAnimator()
    /// Frames render only while the HUD is visible (plus its fade-out), never while idle.
    @State private var isRunning = false
    /// The panel is actually on screen (false while ordered out or with the indicator off).
    @State private var isOnScreen = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let height: CGFloat = 44

    private var animating: Bool { isRunning && isOnScreen }

    var body: some View {
        pill
            .scaleEffect(isVisible || reduceMotion ? 1 : 0.9, anchor: .bottom)
            .opacity(isVisible ? 1 : 0)
            .padding(.bottom, 40)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .background(WindowVisibilityReader(isOnScreen: $isOnScreen))
            .animation(reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.36, dampingFraction: 0.82), value: isVisible)
            .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.86), value: title)
            .onChange(of: glowState, initial: true) { _, state in
                animator.set(state, at: Date().timeIntervalSinceReferenceDate)
            }
            .onChange(of: isVisible, initial: true) { _, visible in
                if visible {
                    isRunning = true
                } else {
                    Task {
                        try? await Task.sleep(for: .milliseconds(600))
                        if !isVisible { isRunning = false }
                    }
                }
            }
            .environment(\.colorScheme, .dark)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(accessibilityText)
    }

    // MARK: - Pill

    /// Only the voice line (and the working label's pulse) redraw per frame; the text, chip and
    /// shadowed capsule are laid out only when they change.
    private var pill: some View {
        HStack(spacing: 10) {
            TimelineView(.animation(minimumInterval: 1 / 60, paused: !animating)) { timeline in
                let now = timeline.date.timeIntervalSinceReferenceDate
                let _ = animator.advance(level: reduceMotion ? 0 : Double(dictation.level), at: now)
                VoiceLine(
                    phase: animator.phase, time: now.truncatingRemainder(dividingBy: 10_000),
                    energy: animator.energy, sample: animator.sample(at: now))
            }
            .frame(width: 30, height: 30)

            label

            if let chip = modeChip {
                Label(chip.title, systemImage: chip.symbol)
                    .labelStyle(.titleAndIcon)
                    .font(.oria(11, .semibold))
                    .foregroundStyle(OriaTheme.secondaryText)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .overlay(Capsule().strokeBorder(.white.opacity(0.25), lineWidth: 1))
                    .fixedSize()
            }
        }
        .padding(.leading, 7)
        .padding(.trailing, 16)
        .frame(height: Self.height)
        .frame(minWidth: 132)
        .background {
            // The shadow belongs to the static capsule, not the changing content above it.
            Capsule(style: .continuous).fill(.black)
                .shadow(color: .black.opacity(0.35), radius: 10, y: 4)
                .overlay(Capsule(style: .continuous).strokeBorder(OriaTheme.ring, lineWidth: 1))
        }
    }

    @ViewBuilder
    private var label: some View {
        if glowState == .working, !reduceMotion {
            TimelineView(.animation(minimumInterval: 1 / 30, paused: !animating)) { timeline in
                let time = timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 10_000)
                labelText(pulse: 0.62 + 0.38 * (0.5 + 0.5 * cos(time * 4.2)))
            }
        } else {
            labelText(pulse: 1)
        }
    }

    private func labelText(pulse: Double) -> some View {
        Text(title)
            .font(.oria(13.5, .medium))
            .lineLimit(1)
            .truncationMode(.head)
            .foregroundStyle(.white.opacity((isPlaceholder ? 0.7 : 0.96) * pulse))
            .frame(maxWidth: 340, alignment: .leading)
            .fixedSize(horizontal: true, vertical: false)
    }

    // MARK: - State

    private var isVisible: Bool {
        if dictation.notice != nil { return true }
        switch dictation.phase {
        case .idle, .cancelled, .failed: return false
        default: return true
        }
    }

    private var glowState: GlowState {
        if let notice = dictation.notice {
            return notice.isError ? .attention : .working
        }
        switch dictation.phase {
        case .preparing, .listening: return .listening
        case .finalizingAudio, .transcribing, .processing, .inserting: return .working
        case .completed: return .success
        case .idle, .cancelled, .failed: return .hidden
        }
    }

    private var title: String {
        if let notice = dictation.notice { return notice.message }
        let editing = dictation.isEditingSelection
        switch dictation.phase {
        case .preparing: return editing ? "Say how to edit…" : "Listening…"
        case .listening:
            let partial = dictation.partialText.trimmingCharacters(in: .whitespaces)
            if partial.isEmpty { return editing ? "Say how to edit…" : "Listening…" }
            return partial
        case .finalizingAudio, .transcribing: return "Transcribing…"
        case .processing, .inserting: return editing ? "Editing…" : "Writing…"
        case .completed: return editing ? "Edited" : "Done"
        default: return ""
        }
    }

    private var isPlaceholder: Bool {
        title.hasSuffix("…") && dictation.partialText.isEmpty
    }

    private var modeChip: (title: String, symbol: String)? {
        guard dictation.notice == nil, dictation.phase.isRecording else { return nil }
        if dictation.isEditingSelection { return ("Edit", "pencil") }
        let mode = dictation.activeMode
        guard mode != .natural else { return nil }
        return (mode.displayName, mode.symbolName)
    }

    private var accessibilityText: String {
        title.isEmpty ? "Oria" : "Oria: \(title)"
    }
}
