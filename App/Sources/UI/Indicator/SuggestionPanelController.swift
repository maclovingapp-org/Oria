import AppKit
import SwiftUI
import OriaCore

/// A small clickable card offering to add a learned word to the dictionary.
///
/// Non-activating: clicking it never takes keyboard focus from the app the user is typing in.
@MainActor
final class SuggestionPanelController {
    private let panel: NSPanel
    private let learning: VocabularyLearning

    init(learning: VocabularyLearning) {
        self.learning = learning
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 380, height: 92),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true)
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        let hosting = FirstMouseHostingView(rootView: SuggestionCard(learning: learning))
        hosting.frame = panel.contentView?.bounds ?? .zero
        hosting.autoresizingMask = [.width, .height]
        panel.contentView = hosting
        observe()
    }

    private func observe() {
        withObservationTracking {
            _ = learning.suggestion
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                self?.update()
                self?.observe()
            }
        }
    }

    private func update() {
        if learning.suggestion != nil {
            position()
            panel.orderFrontRegardless()
            NSAccessibility.post(element: panel, notification: .announcementRequested, userInfo: [
                .announcement: "Oria suggestion: add \(learning.suggestion?.corrected ?? "") to your dictionary",
                .priority: NSAccessibilityPriorityLevel.medium.rawValue,
            ])
        } else {
            panel.orderOut(nil)
        }
    }

    private func position() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }
        let size = panel.frame.size
        // Above the recording pill's position.
        panel.setFrameOrigin(NSPoint(x: visible.midX - size.width / 2, y: visible.minY + 84))
    }
}

/// Lets the first click on a button in a non-key panel act immediately.
private final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private struct SuggestionCard: View {
    let learning: VocabularyLearning

    var body: some View {
        if let suggestion = learning.suggestion {
            HStack(spacing: 12) {
                IconTile(symbol: "character.book.closed", size: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Always write “\(suggestion.corrected)”?")
                        .font(.oria(13, .semibold))
                        .lineLimit(1)
                    Text("Instead of “\(suggestion.heard)” — adds it to your dictionary.")
                        .font(.oria(11))
                        .foregroundStyle(OriaTheme.secondaryText)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Button("Not Now") { learning.dismiss() }
                    .buttonStyle(OriaButtonStyle(compact: true))
                Button("Add") { learning.accept() }
                    .buttonStyle(OriaButtonStyle(kind: .primary, compact: true))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.black)
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(OriaTheme.ring, lineWidth: 1))
                    .shadow(color: .black.opacity(0.3), radius: 10, y: 3)
            }
            .oriaThemed()
            .padding(8)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Dictionary suggestion")
        }
    }
}
