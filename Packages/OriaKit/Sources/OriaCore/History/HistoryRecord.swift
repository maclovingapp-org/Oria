import Foundation

/// One completed dictation, stored locally.
public struct HistoryRecord: Identifiable, Hashable, Sendable {
    public var id: UUID
    public var createdAt: Date
    public var finalText: String
    /// Recognizer output before cleanup. Nil when "Store raw transcription" is off.
    public var rawText: String?
    /// Seconds of recorded audio.
    public var duration: TimeInterval
    public var applicationBundleIdentifier: String?
    public var applicationName: String?
    public var mode: DictationMode
    public var speechModel: String
    public var processingModel: String
    public var speechLatency: TimeInterval
    public var processingLatency: TimeInterval?
    public var totalLatency: TimeInterval
    /// Relative path inside Oria's Recordings folder when audio retention is on.
    public var audioFileName: String?

    public init(
        id: UUID = UUID(),
        createdAt: Date = Date(),
        finalText: String,
        rawText: String?,
        duration: TimeInterval,
        applicationBundleIdentifier: String?,
        applicationName: String?,
        mode: DictationMode,
        speechModel: String,
        processingModel: String,
        speechLatency: TimeInterval,
        processingLatency: TimeInterval?,
        totalLatency: TimeInterval,
        audioFileName: String? = nil
    ) {
        self.id = id
        self.createdAt = createdAt
        self.finalText = finalText
        self.rawText = rawText
        self.duration = duration
        self.applicationBundleIdentifier = applicationBundleIdentifier
        self.applicationName = applicationName
        self.mode = mode
        self.speechModel = speechModel
        self.processingModel = processingModel
        self.speechLatency = speechLatency
        self.processingLatency = processingLatency
        self.totalLatency = totalLatency
        self.audioFileName = audioFileName
    }
}

public struct HistoryQuery: Sendable, Equatable {
    public var searchText: String
    public var bundleIdentifier: String?
    public var mode: DictationMode?
    public var since: Date?
    public var limit: Int
    /// Keyset paging: only records created before this date (the last row of the previous page).
    public var before: Date?

    public init(
        searchText: String = "", bundleIdentifier: String? = nil, mode: DictationMode? = nil, since: Date? = nil,
        limit: Int = 500, before: Date? = nil
    ) {
        self.before = before
        self.searchText = searchText
        self.bundleIdentifier = bundleIdentifier
        self.mode = mode
        self.since = since
        self.limit = limit
    }
}
