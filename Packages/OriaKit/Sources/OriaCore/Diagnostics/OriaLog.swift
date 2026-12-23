import Foundation
import OSLog

/// Structured logging. Dictated text, audio and clipboard contents are never logged in
/// production; use `OriaLog.redacted(_:)` for anything derived from user content.
public enum OriaLog {
    public static let subsystem = "com.oria.app"

    public enum Category: String, CaseIterable, Sendable {
        case app = "App"
        case audio = "Audio"
        case stt = "STT"
        case ai = "AI"
        case insertion = "Insertion"
        case hotkey = "Hotkey"
        case permissions = "Permissions"
        case model = "Model"
        case history = "History"
    }

    public static func logger(_ category: Category) -> Logger {
        Logger(subsystem: subsystem, category: category.rawValue)
    }

    /// Set `ORIA_LOG_TRANSCRIPTS=1` in a Debug build's environment to log transcript text.
    public static var transcriptLoggingEnabled: Bool {
        #if DEBUG
            ProcessInfo.processInfo.environment["ORIA_LOG_TRANSCRIPTS"] == "1"
        #else
            false
        #endif
    }

    /// Describes user content without revealing it (length and word count only).
    public static func redacted(_ text: String) -> String {
        if transcriptLoggingEnabled { return text }
        let words = text.split(whereSeparator: { $0.isWhitespace }).count
        return "<\(text.count) chars, \(words) words>"
    }
}
