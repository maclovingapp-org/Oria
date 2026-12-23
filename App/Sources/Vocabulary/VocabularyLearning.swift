import Foundation
import Observation
import OriaCore

/// Notices when the user fixes a term Oria typed ("Super Base" → "Supabase") and offers to
/// add it to the dictionary.
///
/// Privacy: only the span Oria itself inserted (plus a few characters) is re-read, only while
/// it's being tracked, only in memory, and only when the user turned this on.
@MainActor
@Observable
final class VocabularyLearning {
    struct Suggestion: Identifiable, Equatable {
        let id = UUID()
        let heard: String
        let corrected: String
    }

    private(set) var suggestion: Suggestion?

    @ObservationIgnored private let vocabulary: VocabularyService
    @ObservationIgnored private var tracked: Tracked?
    @ObservationIgnored private var checkTask: Task<Void, Never>?
    @ObservationIgnored private var dismissTask: Task<Void, Never>?
    @ObservationIgnored private let logger = OriaLog.logger(.app)

    private struct Tracked {
        let element: FocusedElement
        let location: Int
        let text: String
    }

    /// Re-check after the user has had time to fix a word, and again a bit later.
    static let checkDelays: [Duration] = [.seconds(12), .seconds(40)]
    static let suggestionLifetime: Duration = .seconds(20)

    init(vocabulary: VocabularyService) {
        self.vocabulary = vocabulary
    }

    /// Starts watching text that was just inserted. Replaces any previous tracking.
    func track(element: FocusedElement, location: Int, text: String) {
        tracked = Tracked(element: element, location: location, text: text)
        checkTask?.cancel()
        checkTask = Task { [weak self] in
            for delay in Self.checkDelays {
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled, let self else { return }
                if self.check() { return }
            }
            self?.tracked = nil
        }
    }

    /// Checks immediately (e.g. when the next dictation starts) and stops tracking.
    func checkNow() {
        guard tracked != nil else { return }
        checkTask?.cancel()
        _ = check()
        tracked = nil
    }

    func stopTracking() {
        checkTask?.cancel()
        tracked = nil
    }

    func accept() {
        guard let suggestion else { return }
        vocabulary.add(VocabularyEntry(term: suggestion.corrected, spokenForms: [suggestion.heard.lowercased()]))
        logger.info("Added a learned dictionary entry")
        clearSuggestion()
    }

    func dismiss() {
        clearSuggestion()
    }

    /// Returns true when tracking is finished (a suggestion was found or the text is gone).
    private func check() -> Bool {
        guard let tracked else { return true }
        let length = (tracked.text as NSString).length + 40
        guard let current = tracked.element.string(in: CFRange(location: tracked.location, length: length))
            ?? tracked.element.string(in: CFRange(location: tracked.location, length: (tracked.text as NSString).length))
        else {
            self.tracked = nil
            return true
        }
        let known = Set(vocabulary.entries.map(\.output))
        guard let correction = CorrectionDetector.detect(inserted: tracked.text, current: current, knownTerms: known) else {
            return false
        }
        self.tracked = nil
        show(Suggestion(heard: correction.heard, corrected: correction.corrected))
        return true
    }

    private func show(_ new: Suggestion) {
        suggestion = new
        dismissTask?.cancel()
        dismissTask = Task { [weak self] in
            try? await Task.sleep(for: Self.suggestionLifetime)
            guard !Task.isCancelled else { return }
            self?.clearSuggestion()
        }
    }

    private func clearSuggestion() {
        dismissTask?.cancel()
        suggestion = nil
    }
}
