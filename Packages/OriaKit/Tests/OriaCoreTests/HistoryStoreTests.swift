import Foundation
import Testing
@testable import OriaCore

@Suite("History store")
struct HistoryStoreTests {
    func makeStore() throws -> (HistoryStore, URL) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("OriaTests-\(UUID().uuidString)")
        let url = directory.appendingPathComponent("History.sqlite")
        return (try HistoryStore(url: url), directory)
    }

    func record(_ text: String, app: String? = "com.apple.Notes", mode: DictationMode = .natural, date: Date = Date()) -> HistoryRecord {
        HistoryRecord(
            createdAt: date, finalText: text, rawText: "raw " + text, duration: 2, applicationBundleIdentifier: app,
            applicationName: app.map { $0.components(separatedBy: ".").last ?? $0 }, mode: mode,
            speechModel: "parakeet", processingModel: "rules", speechLatency: 0.05, processingLatency: 0.3, totalLatency: 0.4)
    }

    /// "Clear History" promises permanent deletion: the text must not survive in the database
    /// file or its write-ahead log.
    @Test func deletedTextLeavesNoTraceOnDisk() async throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let marker = "ZebraMarker\(UUID().uuidString.prefix(8))"
        try await store.insert(record("secret \(marker) text"))
        try await store.insert(record("keep this one"))
        try await store.deleteAll()
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        for file in files {
            let bytes = try Data(contentsOf: file)
            #expect(bytes.range(of: Data(marker.utf8)) == nil, "found deleted text in \(file.lastPathComponent)")
        }
    }

    @Test func pagesWithoutGapsOrRepeats() async throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let base = Date(timeIntervalSince1970: 1_000_000)
        for index in 0..<25 { try await store.insert(record("Note \(index)", date: base.addingTimeInterval(Double(index)))) }
        var seen: [String] = []
        var before: Date?
        while true {
            let page = try await store.records(matching: HistoryQuery(limit: 10, before: before))
            if page.isEmpty { break }
            seen += page.map(\.finalText)
            before = page.last?.createdAt
        }
        #expect(seen == (0..<25).reversed().map { "Note \($0)" })
    }

    @Test func insertAndQuery() async throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = record("Hello Kevin", date: Date(timeIntervalSinceNow: -60))
        let second = record("Deploy with 100% confidence_ok", app: "com.apple.mail", mode: .professional)
        try await store.insert(first)
        try await store.insert(second)

        let all = try await store.records()
        #expect(all.map(\.id) == [second.id, first.id])  // newest first
        #expect(all.last?.finalText == first.finalText)
        #expect(abs((all.last?.createdAt ?? .distantPast).timeIntervalSince(first.createdAt)) < 0.001)

        #expect(try await store.records(matching: HistoryQuery(searchText: "kevin")).map(\.id) == [first.id])
        #expect(try await store.records(matching: HistoryQuery(searchText: "100%")).map(\.id) == [second.id])
        // LIKE wildcards are escaped: "%" and "_" match only themselves.
        #expect(try await store.records(matching: HistoryQuery(searchText: "0%c")).isEmpty)
        #expect(try await store.records(matching: HistoryQuery(searchText: "d_nce")).isEmpty)
        #expect(try await store.records(matching: HistoryQuery(searchText: "e_o")).count == 1)
        #expect(try await store.records(matching: HistoryQuery(bundleIdentifier: "com.apple.mail")).count == 1)
        #expect(try await store.records(matching: HistoryQuery(mode: .professional)).count == 1)
        #expect(try await store.records(matching: HistoryQuery(since: Date(timeIntervalSinceNow: -10))).count == 1)
        #expect(try await store.record(id: first.id)?.rawText == first.rawText)
        #expect(try await store.applications().count == 2)
    }

    @Test func deleteAndClear() async throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let a = record("A"), b = record("B")
        try await store.insert(a)
        try await store.insert(b)
        try await store.delete(id: a.id)
        #expect(try await store.count() == 1)
        try await store.clearRawText()
        #expect(try await store.records().first?.rawText == nil)
        try await store.deleteAll()
        #expect(try await store.count() == 0)
    }

    @Test func persistsAcrossReopen() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("OriaTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("History.sqlite")
        let saved = record("Persist me")
        do {
            let store = try HistoryStore(url: url)
            try await store.insert(saved)
        }
        let reopened = try HistoryStore(url: url)
        #expect(try await reopened.records().first?.id == saved.id)
    }

    @Test func audioExpiry() async throws {
        let (store, directory) = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        var old = record("Old", date: Date(timeIntervalSinceNow: -3 * 86_400))
        old.audioFileName = "old.wav"
        var fresh = record("Fresh")
        fresh.audioFileName = "fresh.wav"
        try await store.insert(old)
        try await store.insert(fresh)
        let expired = try await store.expireAudio(olderThan: Date(timeIntervalSinceNow: -86_400))
        #expect(expired == ["old.wav"])
        #expect(try await store.record(id: old.id)?.audioFileName == nil)
        #expect(try await store.record(id: fresh.id)?.audioFileName == "fresh.wav")
    }
}
