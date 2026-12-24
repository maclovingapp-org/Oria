import AVFoundation
import Foundation
import Observation
import OriaCore

/// Records completed dictations locally and enforces the audio retention policy.
@MainActor
@Observable
final class HistoryService {
    /// Bumped after every write so views can reload.
    private(set) var revision = 0
    private(set) var lastError: String?

    @ObservationIgnored let store: HistoryStore?
    @ObservationIgnored private let paths: OriaPaths
    @ObservationIgnored private let logger = OriaLog.logger(.history)

    init(paths: OriaPaths) {
        self.paths = paths
        do {
            let opened = try HistoryStore.open(url: paths.historyDatabase)
            store = opened.store
            if opened.setAside != nil {
                lastError = "The history database was damaged. It was set aside and a new one was started."
                OriaLog.logger(.history).error("Damaged history database set aside")
            }
        } catch {
            store = nil
            lastError = error.localizedDescription
            OriaLog.logger(.history).error("History unavailable: \(error.localizedDescription, privacy: .public)")
        }
    }

    func record(_ record: HistoryRecord, audio: AudioSamples?, settings: OriaSettings) {
        guard settings.historyEnabled, let store else { return }
        var record = record
        if !settings.storeRawTranscript { record.rawText = nil }
        let keepAudio = settings.audioRetention != .never
        let retention = settings.audioRetention
        let paths = paths
        Task {
            do {
                // The WAV write (and any cleanup) runs off the main thread.
                if let audio, keepAudio {
                    let id = record.id
                    record.audioFileName = await Task.detached(priority: .utility) {
                        Self.saveAudio(audio, id: id, paths: paths)
                    }.value
                }
                try await store.insert(record)
                self.revision += 1
                // Long-running sessions: expire old recordings as new ones arrive, not only at launch.
                if keepAudio { await self.enforceRetention(retention) }
            } catch {
                self.lastError = error.localizedDescription
                self.logger.error("History write failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    func delete(_ id: UUID) async {
        guard let store else { return }
        if let record = try? await store.record(id: id), let file = record.audioFileName
        {
            try? FileManager.default.removeItem(at: paths.recordings.appendingPathComponent(file))
        }
        try? await store.delete(id: id)
        revision += 1
    }

    func deleteAll() async {
        try? await store?.deleteAll()
        let recordings = paths.recordings
        await Task.detached(priority: .utility) { try? FileManager.default.removeItem(at: recordings) }.value
        revision += 1
    }

    func clearRawTranscripts() async {
        try? await store?.clearRawText()
        revision += 1
    }

    /// Deletes recordings older than the retention period.
    func enforceRetention(_ retention: AudioRetention) async {
        guard let store else { return }
        let cutoff: Date
        switch retention.interval {
        case .none: return  // forever
        case .some(let interval): cutoff = Date().addingTimeInterval(-interval)
        }
        let expired = (try? await store.expireAudio(olderThan: cutoff)) ?? []
        let recordings = paths.recordings
        await Task.detached(priority: .utility) {
            for file in expired {
                try? FileManager.default.removeItem(at: recordings.appendingPathComponent(file))
            }
            // Also recordings no history entry points to (Oria quit between writing the two).
            OriaPaths.removeFiles(in: recordings, writtenBefore: cutoff)
            if retention == .never { try? FileManager.default.removeItem(at: recordings) }
        }.value
        if !expired.isEmpty { revision += 1 }
    }

    func audioURL(for record: HistoryRecord) -> URL? {
        guard let name = record.audioFileName else { return nil }
        let url = paths.recordings.appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    private nonisolated static func saveAudio(_ audio: AudioSamples, id: UUID, paths: OriaPaths) -> String? {
        let logger = OriaLog.logger(.history)
        guard !audio.samples.isEmpty else { return nil }
        do {
            try paths.ensureDirectory(paths.recordings)
            let name = "\(id.uuidString).wav"
            let url = paths.recordings.appendingPathComponent(name)
            let format = AVAudioFormat(standardFormatWithSampleRate: Double(AudioSamples.sampleRate), channels: 1)!
            let file = try AVAudioFile(forWriting: url, settings: format.settings)
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(audio.samples.count)) else {
                return nil
            }
            buffer.frameLength = AVAudioFrameCount(audio.samples.count)
            if let channel = buffer.floatChannelData?[0] {
                audio.samples.withUnsafeBufferPointer { channel.update(from: $0.baseAddress!, count: $0.count) }
            }
            try file.write(from: buffer)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            return name
        } catch {
            logger.error("Saving audio failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }
}
