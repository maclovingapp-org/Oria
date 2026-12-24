import Foundation
import SQLite3

public enum HistoryStoreError: Error, LocalizedError, Sendable {
    case openFailed(String)
    case statementFailed(String)
    case damaged

    public var errorDescription: String? {
        switch self {
        case .openFailed(let message): "Couldn't open the history database: \(message)"
        case .statementFailed(let message): "History database error: \(message)"
        case .damaged: "The history database is damaged."
        }
    }
}

/// Local dictation history in a single SQLite file. Everything stays on this Mac.
public actor HistoryStore {
    /// Owns the SQLite handle; only ever used from the actor.
    private final class Connection: @unchecked Sendable {
        let handle: OpaquePointer
        init(_ handle: OpaquePointer) { self.handle = handle }
        deinit { sqlite3_close(handle) }
    }

    private let connection: Connection
    private var database: OpaquePointer { connection.handle }
    private let url: URL

    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    /// Opens the history. A damaged database is set aside (not deleted) and a new one started, so history
    /// keeps working afterwards.
    public static func open(url: URL) throws -> (store: HistoryStore, setAside: URL?) {
        do {
            return (try HistoryStore(url: url), nil)
        } catch HistoryStoreError.damaged {
            let moved = OriaPaths.setAsideUnreadable(url)
            for suffix in ["-wal", "-shm"] { try? FileManager.default.removeItem(atPath: url.path + suffix) }
            return (try HistoryStore(url: url), moved)
        }
    }

    public init(url: URL) throws {
        self.url = url
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var handle: OpaquePointer?
        // The actor serializes all access, so SQLite's own mutex isn't needed.
        let flags = SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOMUTEX
        guard sqlite3_open_v2(url.path, &handle, flags, nil) == SQLITE_OK, let handle else {
            let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "unknown error"
            sqlite3_close(handle)
            throw HistoryStoreError.openFailed(message)
        }
        connection = Connection(handle)
        // Keep the file private to this user.
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        try Self.migrate(handle)
        // Fold the write-ahead log into the database file (it otherwise only happens on close,
        // which a quitting app never reaches).
        Self.checkpoint(handle)
    }

    /// Writes the write-ahead log into the database and truncates it. Run after deletions so
    /// removed transcripts don't linger in the `-wal` file.
    private static func checkpoint(_ db: OpaquePointer) {
        sqlite3_wal_checkpoint_v2(db, nil, SQLITE_CHECKPOINT_TRUNCATE, nil, nil)
    }

    private static func migrate(_ db: OpaquePointer) throws {
        let schema = """
            PRAGMA journal_mode = WAL;
            PRAGMA synchronous = NORMAL;
            PRAGMA secure_delete = ON;
            PRAGMA journal_size_limit = 1048576;
            CREATE TABLE IF NOT EXISTS dictations (
                id TEXT PRIMARY KEY,
                created_at REAL NOT NULL,
                final_text TEXT NOT NULL,
                raw_text TEXT,
                duration REAL NOT NULL,
                app_bundle_id TEXT,
                app_name TEXT,
                mode TEXT NOT NULL,
                speech_model TEXT NOT NULL,
                processing_model TEXT NOT NULL,
                speech_latency REAL NOT NULL,
                processing_latency REAL,
                total_latency REAL NOT NULL,
                audio_file TEXT
            );
            CREATE INDEX IF NOT EXISTS dictations_created_at ON dictations(created_at DESC);
            """
        let status = sqlite3_exec(db, schema, nil, nil, nil)
        if status == SQLITE_CORRUPT || status == SQLITE_NOTADB { throw HistoryStoreError.damaged }
        guard status == SQLITE_OK else {
            throw HistoryStoreError.statementFailed(String(cString: sqlite3_errmsg(db)))
        }
    }

    // MARK: - Writes

    public func insert(_ record: HistoryRecord) throws {
        let sql = """
            INSERT OR REPLACE INTO dictations
            (id, created_at, final_text, raw_text, duration, app_bundle_id, app_name, mode, speech_model,
             processing_model, speech_latency, processing_latency, total_latency, audio_file)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """
        try execute(sql) { statement in
            bind(statement, 1, record.id.uuidString)
            sqlite3_bind_double(statement, 2, record.createdAt.timeIntervalSince1970)
            bind(statement, 3, record.finalText)
            bind(statement, 4, record.rawText)
            sqlite3_bind_double(statement, 5, record.duration)
            bind(statement, 6, record.applicationBundleIdentifier)
            bind(statement, 7, record.applicationName)
            bind(statement, 8, record.mode.rawValue)
            bind(statement, 9, record.speechModel)
            bind(statement, 10, record.processingModel)
            sqlite3_bind_double(statement, 11, record.speechLatency)
            if let processing = record.processingLatency {
                sqlite3_bind_double(statement, 12, processing)
            } else {
                sqlite3_bind_null(statement, 12)
            }
            sqlite3_bind_double(statement, 13, record.totalLatency)
            bind(statement, 14, record.audioFileName)
        }
    }

    // Deletions overwrite the removed text (secure_delete) and then checkpoint, so deleted
    // dictations are gone from both the database and its write-ahead log.

    public func delete(id: UUID) throws {
        try execute("DELETE FROM dictations WHERE id = ?") { bind($0, 1, id.uuidString) }
        Self.checkpoint(database)
    }

    public func deleteAll() throws {
        try execute("DELETE FROM dictations") { _ in }
        try execute("VACUUM") { _ in }
        Self.checkpoint(database)
    }

    /// Removes the stored raw transcripts (used when the user turns raw storage off).
    public func clearRawText() throws {
        try execute("UPDATE dictations SET raw_text = NULL") { _ in }
        Self.checkpoint(database)
    }

    /// Clears audio references older than `date`; returns the file names that should be deleted.
    public func expireAudio(olderThan date: Date) throws -> [String] {
        var files: [String] = []
        try query("SELECT audio_file FROM dictations WHERE audio_file IS NOT NULL AND created_at < ?") { statement in
            sqlite3_bind_double(statement, 1, date.timeIntervalSince1970)
        } row: { statement in
            if let name = Self.string(statement, 0) { files.append(name) }
        }
        try execute("UPDATE dictations SET audio_file = NULL WHERE audio_file IS NOT NULL AND created_at < ?") {
            sqlite3_bind_double($0, 1, date.timeIntervalSince1970)
        }
        return files
    }

    // MARK: - Reads

    public func records(matching query: HistoryQuery = HistoryQuery()) throws -> [HistoryRecord] {
        var clauses: [String] = []
        var binders: [(OpaquePointer, Int32) -> Void] = []
        let search = query.searchText.trimmingCharacters(in: .whitespaces)
        if !search.isEmpty {
            clauses.append("(final_text LIKE ? ESCAPE '\\' OR raw_text LIKE ? ESCAPE '\\')")
            let pattern = "%" + Self.escapeLike(search) + "%"
            binders.append { statement, index in self.bind(statement, index, pattern) }
            binders.append { statement, index in self.bind(statement, index, pattern) }
        }
        if let bundle = query.bundleIdentifier {
            clauses.append("app_bundle_id = ?")
            binders.append { statement, index in self.bind(statement, index, bundle) }
        }
        if let mode = query.mode {
            clauses.append("mode = ?")
            binders.append { statement, index in self.bind(statement, index, mode.rawValue) }
        }
        if let since = query.since {
            clauses.append("created_at >= ?")
            binders.append { statement, index in sqlite3_bind_double(statement, index, since.timeIntervalSince1970) }
        }
        if let before = query.before {
            clauses.append("created_at < ?")
            binders.append { statement, index in sqlite3_bind_double(statement, index, before.timeIntervalSince1970) }
        }
        var sql = "SELECT id, created_at, final_text, raw_text, duration, app_bundle_id, app_name, mode, speech_model, processing_model, speech_latency, processing_latency, total_latency, audio_file FROM dictations"
        if !clauses.isEmpty { sql += " WHERE " + clauses.joined(separator: " AND ") }
        sql += " ORDER BY created_at DESC LIMIT \(max(1, query.limit))"

        var results: [HistoryRecord] = []
        try self.query(sql) { statement in
            for (offset, binder) in binders.enumerated() { binder(statement, Int32(offset + 1)) }
        } row: { statement in
            if let record = Self.record(from: statement) { results.append(record) }
        }
        return results
    }

    public func record(id: UUID) throws -> HistoryRecord? {
        var result: HistoryRecord?
        try query(
            "SELECT id, created_at, final_text, raw_text, duration, app_bundle_id, app_name, mode, speech_model, processing_model, speech_latency, processing_latency, total_latency, audio_file FROM dictations WHERE id = ?"
        ) { statement in
            bind(statement, 1, id.uuidString)
        } row: { statement in
            result = Self.record(from: statement)
        }
        return result
    }

    public func count() throws -> Int {
        var total = 0
        try query("SELECT COUNT(*) FROM dictations") { _ in } row: { total = Int(sqlite3_column_int64($0, 0)) }
        return total
    }

    /// Distinct apps that appear in history, for the filter menu.
    public func applications() throws -> [(bundleIdentifier: String, name: String)] {
        var apps: [(String, String)] = []
        try query("SELECT app_bundle_id, MAX(app_name) FROM dictations WHERE app_bundle_id IS NOT NULL GROUP BY app_bundle_id ORDER BY MAX(app_name)") { _ in
        } row: { statement in
            if let bundle = Self.string(statement, 0) { apps.append((bundle, Self.string(statement, 1) ?? bundle)) }
        }
        return apps
    }

    // MARK: - SQLite helpers

    private func execute(_ sql: String, bind: (OpaquePointer) -> Void) throws {
        let statement = try prepare(sql)
        defer { sqlite3_finalize(statement) }
        bind(statement)
        let result = sqlite3_step(statement)
        guard result == SQLITE_DONE || result == SQLITE_ROW else {
            throw HistoryStoreError.statementFailed(String(cString: sqlite3_errmsg(database)))
        }
    }

    private func query(_ sql: String, bind: (OpaquePointer) -> Void, row: (OpaquePointer) -> Void) throws {
        let statement = try prepare(sql)
        defer { sqlite3_finalize(statement) }
        bind(statement)
        while true {
            let result = sqlite3_step(statement)
            if result == SQLITE_ROW {
                row(statement)
            } else if result == SQLITE_DONE {
                return
            } else {
                throw HistoryStoreError.statementFailed(String(cString: sqlite3_errmsg(database)))
            }
        }
    }

    private func prepare(_ sql: String) throws -> OpaquePointer {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw HistoryStoreError.statementFailed(String(cString: sqlite3_errmsg(database)))
        }
        return statement
    }

    private nonisolated func bind(_ statement: OpaquePointer, _ index: Int32, _ value: String?) {
        if let value {
            sqlite3_bind_text(statement, index, value, -1, Self.transient)
        } else {
            sqlite3_bind_null(statement, index)
        }
    }

    private static func string(_ statement: OpaquePointer, _ column: Int32) -> String? {
        guard sqlite3_column_type(statement, column) != SQLITE_NULL, let text = sqlite3_column_text(statement, column) else {
            return nil
        }
        return String(cString: text)
    }

    private static func record(from statement: OpaquePointer) -> HistoryRecord? {
        guard let idString = string(statement, 0), let id = UUID(uuidString: idString),
            let finalText = string(statement, 2)
        else { return nil }
        return HistoryRecord(
            id: id,
            createdAt: Date(timeIntervalSince1970: sqlite3_column_double(statement, 1)),
            finalText: finalText,
            rawText: string(statement, 3),
            duration: sqlite3_column_double(statement, 4),
            applicationBundleIdentifier: string(statement, 5),
            applicationName: string(statement, 6),
            mode: DictationMode(rawValue: string(statement, 7) ?? "") ?? .natural,
            speechModel: string(statement, 8) ?? "",
            processingModel: string(statement, 9) ?? "",
            speechLatency: sqlite3_column_double(statement, 10),
            processingLatency: sqlite3_column_type(statement, 11) == SQLITE_NULL ? nil : sqlite3_column_double(statement, 11),
            totalLatency: sqlite3_column_double(statement, 12),
            audioFileName: string(statement, 13)
        )
    }

    private static func escapeLike(_ text: String) -> String {
        text.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
    }
}
