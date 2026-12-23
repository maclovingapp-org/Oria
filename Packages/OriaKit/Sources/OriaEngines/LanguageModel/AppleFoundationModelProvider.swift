import Foundation
import OriaCore

#if canImport(FoundationModels)
    import FoundationModels
#endif

/// AI cleanup using Apple's on-device Foundation Models (macOS 26+, Apple Intelligence enabled).
///
/// No download, runs on the Neural Engine, and the system manages its memory. Each dictation
/// uses a fresh session so earlier dictations never leak into later ones.
public actor AppleFoundationModelProvider: TextRewritingProvider {
    public nonisolated let identifier = "apple-foundation"
    public nonisolated let displayName = "Apple Intelligence"

    public enum Availability: Equatable, Sendable {
        case available
        case unsupportedOS
        case deviceNotEligible
        case appleIntelligenceNotEnabled
        case modelNotReady
        case unavailable(String)

        public var explanation: String {
            switch self {
            case .available: "Ready"
            case .unsupportedOS: "Requires macOS 26 or later."
            case .deviceNotEligible: "This Mac doesn't support Apple Intelligence."
            case .appleIntelligenceNotEnabled: "Turn on Apple Intelligence in System Settings."
            case .modelNotReady: "Apple Intelligence is still downloading its model."
            case .unavailable(let reason): reason
            }
        }
    }

    /// A prewarmed session for the next request (type-erased: stored properties can't carry availability).
    private var preparedSession: (mode: DictationMode, session: AnyObject)?

    public init() {}

    public static var availability: Availability {
        #if canImport(FoundationModels)
            if #available(macOS 26.0, *) {
                switch SystemLanguageModel.default.availability {
                case .available:
                    return .available
                case .unavailable(.deviceNotEligible):
                    return .deviceNotEligible
                case .unavailable(.appleIntelligenceNotEnabled):
                    return .appleIntelligenceNotEnabled
                case .unavailable(.modelNotReady):
                    return .modelNotReady
                case .unavailable(let other):
                    return .unavailable(String(describing: other))
                }
            }
        #endif
        return .unsupportedOS
    }

    public func prepare() async throws {
        try prepare(mode: .natural)
    }

    /// Prewarms a session for `mode` so the next dictation skips model setup.
    public func prepare(mode: DictationMode) throws {
        #if canImport(FoundationModels)
            if #available(macOS 26.0, *) {
                guard Self.availability == .available else {
                    throw TextProcessingError.unavailable(Self.availability.explanation)
                }
                if preparedSession?.mode == mode { return }
                let session = Self.makeSession(mode: mode)
                session.prewarm()
                preparedSession = (mode, session)
                return
            }
        #endif
        throw TextProcessingError.unavailable(Availability.unsupportedOS.explanation)
    }

    public func process(_ request: TextProcessingRequest) async throws -> String {
        #if canImport(FoundationModels)
            if #available(macOS 26.0, *) {
                guard Self.availability == .available else {
                    throw TextProcessingError.unavailable(Self.availability.explanation)
                }
                let session: LanguageModelSession
                if let prepared = preparedSession, prepared.mode == request.mode, let cached = prepared.session as? LanguageModelSession {
                    session = cached
                } else {
                    session = Self.makeSession(mode: request.mode)
                }
                preparedSession = nil

                let text = CleanupPrompts.userMessage(for: request.text, vocabulary: request.vocabulary)
                // Output is never much longer than the input; cap generation to bound latency.
                let inputTokensEstimate = request.text.count / 3 + 16
                let options = GenerationOptions(
                    samplingMode: .greedy, maximumResponseTokens: min(2048, inputTokensEstimate * 2 + 64))
                do {
                    let response = try await session.respond(to: text, options: options)
                    // Warm the next session in the background of this actor.
                    try? prepare(mode: request.mode)
                    return response.content
                } catch let error as LanguageModelSession.GenerationError {
                    throw TextProcessingError.generationFailed(String(describing: error))
                }
            }
        #endif
        throw TextProcessingError.unavailable(Availability.unsupportedOS.explanation)
    }

    public func rewrite(_ selection: String, instruction: String) async throws -> String {
        #if canImport(FoundationModels)
            if #available(macOS 26.0, *) {
                guard Self.availability == .available else {
                    throw TextProcessingError.unavailable(Self.availability.explanation)
                }
                var instructions = CleanupPrompts.rewriteInstructions + "\n\nExamples:\n"
                for example in CleanupPrompts.rewriteExamples {
                    instructions += "\n" + CleanupPrompts.rewriteMessage(selection: example.selection, instruction: example.instruction)
                        + "\n→ " + example.output + "\n"
                }
                let model = SystemLanguageModel(useCase: .general, guardrails: .permissiveContentTransformations)
                let session = LanguageModelSession(model: model, instructions: instructions)
                let options = GenerationOptions(samplingMode: .greedy, maximumResponseTokens: min(2048, selection.count / 2 + 256))
                do {
                    return try await session.respond(
                        to: CleanupPrompts.rewriteMessage(selection: selection, instruction: instruction), options: options
                    ).content
                } catch let error as LanguageModelSession.GenerationError {
                    throw TextProcessingError.generationFailed(String(describing: error))
                }
            }
        #endif
        throw TextProcessingError.unavailable(Availability.unsupportedOS.explanation)
    }

    public func unload() async {
        preparedSession = nil
    }

    #if canImport(FoundationModels)
        @available(macOS 26.0, *)
        static func makeSession(mode: DictationMode) -> LanguageModelSession {
            // Permissive transformations: dictation may contain any topic; we only transform it.
            let model = SystemLanguageModel(useCase: .general, guardrails: .permissiveContentTransformations)
            return LanguageModelSession(model: model, instructions: CleanupPrompts.instructionsWithExamples(for: mode))
        }
    #endif
}
