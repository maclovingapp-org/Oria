import Foundation

/// Languages offered for multilingual dictation (a curated subset of what Whisper supports).
public enum DictationLanguages {
    public struct Language: Sendable, Hashable, Identifiable {
        public let code: String
        public var id: String { code }
        public var name: String { Locale.current.localizedString(forLanguageCode: code) ?? code }
    }

    public static let common: [Language] = [
        "en", "es", "fr", "de", "it", "pt", "nl", "pl", "sv", "tr", "ru", "uk", "ar", "hi", "bn", "ur", "ja", "ko",
        "zh", "vi", "id", "th", "he", "el", "cs", "ro", "hu", "da", "fi", "no",
    ].map(Language.init(code:))

    /// The languages Cohere Transcribe supports. It can't detect the language, so one is chosen.
    public static let cohere: [Language] = [
        "en", "fr", "de", "es", "it", "pt", "nl", "pl", "el", "ar", "ja", "zh", "vi", "ko",
    ].map(Language.init(code:))

    /// The language Cohere transcribes in: the chosen one if it supports it, otherwise the Mac's
    /// preferred language if supported, otherwise English.
    public static func cohereLanguage(chosen: String?, preferred: [String] = Locale.preferredLanguages) -> String {
        let supported = Set(cohere.map(\.code))
        if let chosen, supported.contains(chosen) { return chosen }
        for identifier in preferred {
            if let code = Locale(identifier: identifier).language.languageCode?.identifier, supported.contains(code) {
                return code
            }
        }
        return "en"
    }
}
