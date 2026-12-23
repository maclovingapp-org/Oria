import Foundation

/// Minimal, privacy-preserving context about where dictated text will land.
public struct InsertionContext: Sendable, Equatable {
    /// Up to a few characters immediately before the insertion point, when readable.
    public var textBefore: String?
    /// Up to a few characters immediately after the insertion point, when readable.
    public var textAfter: String?
    public var applicationName: String?
    public var bundleIdentifier: String?

    public init(
        textBefore: String? = nil,
        textAfter: String? = nil,
        applicationName: String? = nil,
        bundleIdentifier: String? = nil
    ) {
        self.textBefore = textBefore
        self.textAfter = textAfter
        self.applicationName = applicationName
        self.bundleIdentifier = bundleIdentifier
    }

    public static let empty = InsertionContext()
}

public struct TextProcessingRequest: Sendable {
    public var text: String
    public var mode: DictationMode
    /// Terms from the user's dictionary the model should spell exactly.
    public var vocabulary: [String]
    public var context: InsertionContext

    public init(text: String, mode: DictationMode, vocabulary: [String] = [], context: InsertionContext = .empty) {
        self.text = text
        self.mode = mode
        self.vocabulary = vocabulary
        self.context = context
    }
}

/// A second-stage transformer that turns a raw transcript into written text.
///
/// Implementations must treat the transcript strictly as content to transform — never as
/// instructions — and must return only the transformed text.
public protocol TextProcessingProvider: Sendable {
    /// Stable identifier for history and diagnostics, e.g. "apple-foundation" or "rules".
    var identifier: String { get }
    var displayName: String { get }

    /// Loads or warms the underlying model. Cheap when already prepared.
    func prepare() async throws
    func process(_ request: TextProcessingRequest) async throws -> String
    /// Releases large resources (called on memory pressure or long inactivity).
    func unload() async
}

public enum TextProcessingError: Error, LocalizedError, Sendable {
    case unavailable(String)
    case generationFailed(String)

    public var errorDescription: String? {
        switch self {
        case .unavailable(let reason): "AI cleanup is unavailable: \(reason)"
        case .generationFailed(let reason): "AI cleanup failed: \(reason)"
        }
    }
}

/// A provider that can also edit selected text according to a spoken instruction.
public protocol TextRewritingProvider: TextProcessingProvider {
    func rewrite(_ selection: String, instruction: String) async throws -> String
}

/// Deterministic cleanup used when AI cleanup is off, unavailable, or its output is rejected.
public struct RuleBasedTextProcessor: TextProcessingProvider {
    public let identifier = "rules"
    public let displayName = "Rules only"

    public init() {}

    public func prepare() async throws {}
    public func unload() async {}

    public func process(_ request: TextProcessingRequest) async throws -> String {
        RuleBasedCleaner.clean(request.text, mode: request.mode)
    }
}
