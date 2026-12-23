import Foundation
import OriaCore
import OriaEngines

/// Serializes microphone start/stop off the main thread (starting Core Audio can block
/// for 50–500 ms, especially with Bluetooth devices).
actor AudioRecorder {
    private let engine = AudioCaptureEngine()

    func configure(onLevel: @escaping @Sendable (Float) -> Void, onInterruption: @escaping @Sendable () -> Void) {
        engine.onLevel = onLevel
        engine.onInterruption = onInterruption
    }

    func start(deviceUID: String?) throws {
        try engine.start(deviceUID: deviceUID)
    }

    func stop() -> AudioSamples {
        engine.stop()
    }

    func cancel() {
        engine.cancel()
    }

    #if DEBUG
        func debugSimulateConfigurationChange() {
            engine.debugSimulateConfigurationChange()
        }
    #endif

    /// Closes the microphone if no recording is in progress (safety net when going idle).
    func ensureIdle() {
        engine.ensureIdle()
    }

    /// The most recent `seconds` of audio (live preview).
    func recentSamples(seconds: Double) -> AudioSamples {
        engine.recentSamples(seconds: seconds)
    }

    func sampleCount() -> Int {
        engine.sampleCount
    }

    func samples(from offset: Int) -> [Float] {
        engine.samples(from: offset)
    }
}
