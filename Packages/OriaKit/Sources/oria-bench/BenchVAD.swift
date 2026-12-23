import Foundation
import OriaCore
import OriaEngines

enum BenchVAD {
    /// Prints speech probability per 256 ms chunk (with 3 s of silence appended) and where
    /// toggle-mode auto-stop would trigger at each delay.
    static func run(_ url: URL, paths: OriaPaths) async throws {
        let detector = VoiceActivityDetector(paths: paths)
        let started = Date()
        try await detector.prepare(allowDownload: true)
        print(String(format: "VAD ready in %.2fs (downloaded: %@)", Date().timeIntervalSince(started), detector.isDownloaded ? "yes" : "no"))

        var samples = try AudioFileLoader.load(url).samples
        samples.append(contentsOf: repeatElement(0, count: AudioSamples.sampleRate * 3))
        await detector.reset()
        var probabilities: [Float] = []
        var index = 0
        let processingStart = Date()
        while index + VoiceActivityDetector.chunkSize <= samples.count {
            probabilities.append(try await detector.probability(of: Array(samples[index..<(index + VoiceActivityDetector.chunkSize)])))
            index += VoiceActivityDetector.chunkSize
        }
        let perChunk = Date().timeIntervalSince(processingStart) / Double(max(1, probabilities.count))
        print(String(format: "%d chunks, %.2f ms per chunk", probabilities.count, perChunk * 1000))
        print(probabilities.map { $0 >= 0.5 ? "█" : ($0 >= 0.3 ? "▒" : "·") }.joined())

        for delay in AutoStopDelay.allCases where delay != .off {
            var tracker = SpeechActivityTracker(sensitivity: .medium, stopAfterSilence: delay.seconds)
            let stopIndex = probabilities.firstIndex { tracker.add(probability: $0, duration: VoiceActivityDetector.chunkDuration) }
            let audioSeconds = Double(samples.count) / Double(AudioSamples.sampleRate) - 3
            if let stopIndex {
                print(String(format: "%@: stops at %.2fs (speech ends ≈ %.2fs)", delay.displayName, Double(stopIndex + 1) * VoiceActivityDetector.chunkDuration, audioSeconds))
            } else {
                print("\(delay.displayName): no stop")
            }
        }
    }
}
