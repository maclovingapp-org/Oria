import AppKit
import Carbon.HIToolbox
import OriaCore

enum InsertionError: Error, LocalizedError, Equatable {
    case accessibilityNotTrusted
    case secureField
    case nothingToInsert

    var errorDescription: String? {
        switch self {
        case .accessibilityNotTrusted: "Oria needs Accessibility permission to type."
        case .secureField: "Oria doesn't type into password fields."
        case .nothingToInsert: "There was no text to insert."
        }
    }
}

/// Inserts text at the cursor of whatever app is focused.
///
/// 1. Native text fields: write the selection through Accessibility, then confirm via the
///    character count. This keeps the clipboard untouched and is undoable in AppKit views.
/// 2. Everything else (browsers, Electron, terminals, or when the write can't be confirmed):
///    paste with ⌘V, then restore the previous clipboard contents.
///
/// The two are never combined: paste only runs when Accessibility provably inserted nothing.
@MainActor
final class TextInserter {
    enum Method: String {
        case accessibility = "Accessibility"
        case paste = "Paste"
    }

    struct Outcome {
        let method: Method
        let duration: TimeInterval
        /// Where the text went, when the field is readable (for correction learning).
        let element: FocusedElement?
        let location: Int?
    }

    /// Apps whose Accessibility text writes are silently ignored (Chromium, WebKit, Electron)
    /// or whose text areas aren't editable through AX (terminals). Paste directly.
    static let pasteOnlyBundleIdentifiers: Set<String> = [
        "com.google.Chrome", "com.google.Chrome.canary", "com.brave.Browser", "company.thebrowser.Browser",
        "com.microsoft.edgemac", "org.mozilla.firefox", "com.apple.Safari", "com.operasoftware.Opera",
        "com.vivaldi.Vivaldi", "com.tinyspeck.slackmacgap", "com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92",
        "com.anthropic.claudefordesktop", "com.openai.chat", "com.hnc.Discord", "notion.id", "com.figma.Desktop",
        "com.linear", "md.obsidian", "com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.Warp-Stable",
        "com.mitchellh.ghostty", "net.kovidgoyal.kitty", "com.microsoft.teams2", "net.whatsapp.WhatsApp",
    ]

    private let logger = OriaLog.logger(.insertion)
    private let pasteboard = NSPasteboard.general

    /// A clipboard restore waiting for the target app to read a paste. It runs after the
    /// dictation has completed, so the 450 ms wait never delays the next dictation.
    private var pendingRestore: (snapshot: ClipboardSnapshot, changeCount: Int, task: Task<Void, Never>)?
    /// The clipboard copied ahead of a paste, while the user was still speaking.
    private var prefetched: (snapshot: ClipboardSnapshot, changeCount: Int)?

    /// When a dictation into `bundleIdentifier` will be pasted, copies the clipboard now (during
    /// the dictation) rather than between the key release and the text appearing: capturing
    /// every representation can take a while for large content. Reused only if the clipboard
    /// hasn't changed by paste time.
    func prepareForPaste(bundleIdentifier: String?, method: InsertionMethod) {
        prefetched = nil
        let willPaste = method == .paste || (bundleIdentifier.map(Self.pasteOnlyBundleIdentifiers.contains) ?? false)
        guard willPaste else { return }
        // A pending restore already holds the user's clipboard.
        if let pending = pendingRestore, pending.changeCount == pasteboard.changeCount { return }
        prefetched = (ClipboardSnapshot.capture(pasteboard), pasteboard.changeCount)
    }

    func insert(
        _ text: String,
        method preference: InsertionMethod,
        bundleIdentifier: String?,
        submit: Bool
    ) async throws -> Outcome {
        guard !text.isEmpty else { throw InsertionError.nothingToInsert }
        guard AXIsProcessTrusted() else { throw InsertionError.accessibilityNotTrusted }
        let started = Date()

        let focused = FocusedElement.current()
        if focused?.isSecureTextField == true || (focused == nil && FocusedElement.isSecureInputActive) {
            throw InsertionError.secureField
        }

        // One read of the selection (each attribute read is a round trip to the target app).
        let selection = focused?.selectedRange
        let insertionLocation = selection?.location
        var method = Method.paste
        let allowAccessibility =
            preference == .automatic && !(bundleIdentifier.map(Self.pasteOnlyBundleIdentifiers.contains) ?? false)
        if allowAccessibility, let focused, let selection, await insertViaAccessibility(text, into: focused, selection: selection) {
            method = .accessibility
        } else {
            try await paste(text)
        }

        if submit {
            try? await Task.sleep(for: .milliseconds(40))
            postKey(CGKeyCode(kVK_Return), flags: [])
        }

        let duration = Date().timeIntervalSince(started)
        logger.info("Inserted \(OriaLog.redacted(text), privacy: .public) via \(method.rawValue, privacy: .public) in \(Int(duration * 1000))ms")
        return Outcome(method: method, duration: duration, element: focused, location: insertionLocation)
    }

    // MARK: - Accessibility

    /// Returns true if the text was (or may have been) inserted, so paste must not run.
    /// Returns false only when the element provably did not change.
    private func insertViaAccessibility(_ text: String, into element: FocusedElement, selection: CFRange) async -> Bool {
        guard element.isSelectedTextSettable, let countBefore = element.characterCount else { return false }

        let result = element.setSelectedText(text)
        switch result {
        case .success:
            break
        case .cannotComplete:
            // The app didn't answer in time (busy). The write may still land; give it a moment
            // and only fall back to paste if the text provably didn't change.
            try? await Task.sleep(for: .milliseconds(200))
        default:
            return false
        }

        guard let countAfter = element.characterCount else {
            // Can't verify. If the write was accepted, assume it worked: pasting on top of a
            // successful write would duplicate the text.
            return result == .success
        }
        let expected = countBefore - selection.length + (text as NSString).length
        if countAfter == expected { return true }
        if countAfter != countBefore {
            // Something was inserted, just not exactly as predicted (e.g. line endings were
            // normalized). Never paste on top of it.
            logger.info("Accessibility insertion changed length unexpectedly; not pasting")
            return true
        }
        return false
    }

    // MARK: - Reading the selection

    /// The frontmost app's selected text: through Accessibility when possible, otherwise by
    /// copying it (⌘C) and restoring the clipboard. Nil when nothing is selected.
    func selectedText(bundleIdentifier: String?) async -> String? {
        guard AXIsProcessTrusted() else { return nil }
        let focused = FocusedElement.current()
        if focused?.isSecureTextField == true { return nil }
        let useAccessibility = !(bundleIdentifier.map(Self.pasteOnlyBundleIdentifiers.contains) ?? false)
        if useAccessibility, let text = focused?.selectedText, !text.isEmpty { return text }

        flushPendingRestore()
        let snapshot = ClipboardSnapshot.capture(pasteboard)
        let before = pasteboard.changeCount
        postKey(KeyboardLayout.keyCode(for: "c") ?? CGKeyCode(kVK_ANSI_C), flags: .maskCommand)
        var copied: String?
        for _ in 0..<10 {  // up to ~300 ms for the app to respond
            try? await Task.sleep(for: .milliseconds(30))
            if pasteboard.changeCount != before {
                copied = pasteboard.string(forType: .string)
                break
            }
        }
        if pasteboard.changeCount != before { snapshot.restore(to: pasteboard) }
        guard let copied, !copied.isEmpty else { return nil }
        return copied
    }

    // MARK: - Paste

    /// Drops an early clipboard copy that wasn't needed (the dictation didn't paste).
    func discardPreparedPaste() {
        prefetched = nil
    }

    private func paste(_ text: String) async throws {
        // A previous paste may still be waiting to restore. If the clipboard still holds that
        // paste, the user's own clipboard is the one in the pending snapshot: keep it.
        let snapshot: ClipboardSnapshot
        if let pending = pendingRestore, pending.changeCount == pasteboard.changeCount {
            snapshot = pending.snapshot
        } else if let early = prefetched, early.changeCount == pasteboard.changeCount {
            snapshot = early.snapshot
        } else {
            snapshot = ClipboardSnapshot.capture(pasteboard)
        }
        prefetched = nil
        pendingRestore?.task.cancel()
        pendingRestore = nil

        pasteboard.clearContents()
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        // Ask clipboard managers not to record this transient write (nspasteboard.org convention).
        item.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
        item.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.AutoGeneratedType"))
        pasteboard.writeObjects([item])
        let ourChangeCount = pasteboard.changeCount

        postKey(KeyboardLayout.pasteKeyCode, flags: .maskCommand)

        // The target app reads the pasteboard asynchronously while handling ⌘V. Restoring too
        // early would paste the old clipboard, so wait generously, off the dictation's path.
        let task = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else { return }
            self?.finishRestore()
        }
        pendingRestore = (snapshot, ourChangeCount, task)
    }

    private func finishRestore() {
        guard let pending = pendingRestore else { return }
        pendingRestore = nil
        if pasteboard.changeCount == pending.changeCount {
            pending.snapshot.restore(to: pasteboard)
        } else {
            logger.info("Clipboard changed during paste; not restoring")
        }
    }

    /// Restores the clipboard now if a restore is pending (before reading the selection with
    /// ⌘C, and when Oria quits).
    func flushPendingRestore() {
        guard let pending = pendingRestore else { return }
        pending.task.cancel()
        finishRestore()
    }

    private func postKey(_ keyCode: CGKeyCode, flags: CGEventFlags) {
        let source = CGEventSource(stateID: .hidSystemState)
        let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true)
        let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false)
        down?.flags = flags
        up?.flags = flags
        down?.post(tap: .cgAnnotatedSessionEventTap)
        up?.post(tap: .cgAnnotatedSessionEventTap)
    }
}
