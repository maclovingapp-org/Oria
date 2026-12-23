import Foundation
import OriaCore
import OriaEngines

enum BenchDownload {
    static func run(_ id: SpeechModelID, paths: OriaPaths) async throws {
        let store = SpeechModelStore(paths: paths)
        let started = Date()
        try await store.download(id) { fraction in
            print(String(format: "\r%@ %5.1f%%", id.rawValue, fraction * 100), terminator: "")
            fflush(stdout)
        }
        print("\nDownloaded \(id.rawValue) in \(String(format: "%.1f", Date().timeIntervalSince(started)))s")
        if case .downloaded(let size) = store.installState(of: id) {
            print("Size on disk: \(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))")
        }
    }
}

enum BenchSTT {
    struct Sample {
        let url: URL
        let reference: String?
    }

    static func run(modelArgument: String, input: URL, paths: OriaPaths) async throws {
        let store = SpeechModelStore(paths: paths)
        let models: [SpeechModelID] =
            modelArgument == "all"
            ? SpeechModelID.allCases.filter { store.isDownloaded($0) }
            : [SpeechModelID(rawValue: modelArgument)].compactMap { $0 }
        guard !models.isEmpty else {
            print("No downloaded models match '\(modelArgument)'.")
            return
        }
        let samples = try collectSamples(input)
        print("Samples: \(samples.count)\n")

        for id in models {
            let provider = try SpeechEngineHost.makeProvider(id, store: store)
            let memoryBefore = MemoryFootprint.current()
            let loadStart = Date()
            try await provider.load()
            let loadTime = Date().timeIntervalSince(loadStart)
            let memoryAfterLoad = MemoryFootprint.current()

            var totalAudio: TimeInterval = 0
            var totalProcessing: TimeInterval = 0
            var errors = 0
            var referenceWords = 0
            print("== \(id.rawValue) (\(SpeechModelCatalog.descriptor(for: id).friendlyName))")
            print(String(format: "   load %.2fs, memory +%@", loadTime, ByteCountFormatter.string(fromByteCount: memoryAfterLoad - memoryBefore, countStyle: .memory)))
            for sample in samples {
                let audio = try AudioFileLoader.load(sample.url)
                let transcript = try await provider.transcribe(audio, options: TranscriptionOptions())
                totalAudio += audio.duration
                totalProcessing += transcript.processingTime
                var line = String(format: "   %-28@ %5.2fs audio  %4.0fms  ", sample.url.lastPathComponent as NSString, audio.duration, transcript.processingTime * 1000)
                if let reference = sample.reference {
                    let score = WordErrorRate.compute(reference: reference, hypothesis: transcript.text)
                    errors += score.errors
                    referenceWords += score.referenceWords
                    line += String(format: "WER %5.1f%%", score.rate * 100)
                }
                print(line)
                print("      → \(transcript.text)")
            }
            let rtfx = totalProcessing > 0 ? totalAudio / totalProcessing : 0
            var summary = String(format: "   total: %.1fs audio in %.0fms (RTFx %.0f)", totalAudio, totalProcessing * 1000, rtfx)
            if referenceWords > 0 {
                summary += String(format: ", WER %.2f%%", Double(errors) / Double(referenceWords) * 100)
            }
            print(summary)
            print("   peak footprint: \(ByteCountFormatter.string(fromByteCount: MemoryFootprint.peak(), countStyle: .memory))\n")
            await provider.unload()
        }
    }

    static func collectSamples(_ url: URL) throws -> [Sample] {
        var isDirectory: ObjCBool = false
        FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
        let audioExtensions: Set<String> = ["wav", "aiff", "aif", "caf", "m4a", "mp3", "flac"]
        let files: [URL]
        if isDirectory.boolValue {
            files = try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)
                .filter { audioExtensions.contains($0.pathExtension.lowercased()) }
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
        } else {
            files = [url]
        }
        return files.map { file in
            let referenceURL = file.deletingPathExtension().appendingPathExtension("txt")
            let reference = try? String(contentsOf: referenceURL, encoding: .utf8)
            return Sample(url: file, reference: reference?.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }
}
