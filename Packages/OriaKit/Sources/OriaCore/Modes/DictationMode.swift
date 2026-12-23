import Foundation

/// How Oria transforms raw speech into written text.
public enum DictationMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case natural
    case verbatim
    case professional
    case message
    case developer

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .natural: "Natural"
        case .verbatim: "Verbatim"
        case .professional: "Professional"
        case .message: "Message"
        case .developer: "Developer"
        }
    }

    public var summary: String {
        switch self {
        case .natural: "Cleans fillers, repetitions and false starts. Keeps your wording."
        case .verbatim: "Minimal changes. Only punctuation and capitalization."
        case .professional: "Polished, professional writing for email and documents."
        case .message: "Concise and conversational for chat apps."
        case .developer: "Preserves identifiers, commands and technical terms."
        }
    }

    /// SF Symbol used in menus and the recording pill.
    public var symbolName: String {
        switch self {
        case .natural: "text.bubble"
        case .verbatim: "quote.opening"
        case .professional: "briefcase"
        case .message: "message"
        case .developer: "chevron.left.forwardslash.chevron.right"
        }
    }

    /// Whether filler words ("um", "uh") should be stripped deterministically.
    public var removesFillers: Bool { self != .verbatim }
}
