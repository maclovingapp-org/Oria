import AVFoundation
import AudioToolbox
import Foundation
import os
import OriaCore

public enum AudioCaptureError: Error, LocalizedError, Sendable, Equatable {
    case noInputDevice
    case deviceUnavailable(String)
    case startFailed(String)

    public var errorDescription: String? {
        switch self {
        case .noInputDevice: "No microphone is available."
        case .deviceUnavailable(let name): "The microphone \"\(name)\" isn't available."
        case .startFailed(let reason): "The microphone couldn't start. \(reason)"
        }
    }
}

/// Records the microphone into memory as 16 kHz mono Float32. Nothing is written to disk.
///
/// The microphone is only open between `start` and `stop`/`cancel`, so idle Oria never
/// processes audio and the system's recording indicator only shows while dictating.
public final class AudioCaptureEngine: @unchecked Sendable {
    /// Microphone level in 0...1 (perceptual, dB-mapped), delivered on the audio thread.
    public var onLevel: (@Sendable (Float) -> Void)?
    /// Called on the audio/notification thread if the device disappears mid-recording.
    public var onInterruption: (@Sendable () -> Void)?

    private let engine = AVAudioEngine()
    private let logger = OriaLog.logger(.audio)

    private struct Buffer {
        var samples: [Float] = []
        var resampler: AudioResampler?
        var isRecording = false
        /// Identifies the current recording. `start` begins a new one; `stop` and `cancel` end
        /// it. Configuration recovery only ever resumes the recording it started for, so a
        /// recovery racing a stop can never reopen the microphone afterwards.
        var generation = 0
    }

    private let buffer = OSAllocatedUnfairLock(uncheckedState: Buffer())
    private var configurationObserver: NSObjectProtocol?
    /// Serializes engine control (start/stop/recovery) across callers and notification threads.
    private let controlQueue = DispatchQueue(label: "com.oria.audio.control")
    private var deviceUID: String?

    public init() {
        configurationObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
        ) { [weak self] _ in
            guard let self else { return }
            self.controlQueue.async { [weak self] in self?.recoverFromConfigurationChange() }
        }
    }

    /// The device or its format changed (another app started audio, Bluetooth switched
    /// profiles, a device was unplugged). Keep what was recorded and continue on the new
    /// configuration; only give up if no input device is left.
    private func recoverFromConfigurationChange() {
        guard let generation = buffer.withLockUnchecked({ $0.isRecording ? $0.generation : nil }) else {
            // Not recording: make sure nothing is left running (the engine may restart itself
            // around device changes).
            halt()
            return
        }
        logger.info("Audio configuration changed while recording; restarting input")
        do {
            try startEngine(deviceUID: deviceUID, generation: generation)
        } catch {
            logger.error("Could not recover recording: \(error.localizedDescription, privacy: .public)")
            halt()
            let stillCurrent = buffer.withLockUnchecked { state -> Bool in
                guard state.isRecording, state.generation == generation else { return false }
                state.isRecording = false
                return true
            }
            if stillCurrent { onInterruption?() }
        }
    }

    #if DEBUG
        /// Development only: behaves as if the audio hardware configuration changed.
        public func debugSimulateConfigurationChange() {
            controlQueue.async { [weak self] in self?.recoverFromConfigurationChange() }
        }
    #endif

    deinit {
        if let configurationObserver { NotificationCenter.default.removeObserver(configurationObserver) }
    }

    public var isRecording: Bool { buffer.withLockUnchecked { $0.isRecording } }

    /// Starts recording. `deviceUID` nil uses the system default input.
    public func start(deviceUID: String?) throws {
        try controlQueue.sync {
            halt()
            self.deviceUID = deviceUID
            let generation = buffer.withLockUnchecked { state -> Int in
                state.generation += 1
                state.isRecording = true
                state.samples.removeAll(keepingCapacity: true)
                state.samples.reserveCapacity(AudioSamples.sampleRate * 30)
                return state.generation
            }
            do {
                try startEngine(deviceUID: deviceUID, generation: generation)
            } catch {
                buffer.withLockUnchecked { state in
                    if state.generation == generation { state.isRecording = false }
                }
                throw error
            }
        }
    }

    /// Stops the engine if no recording is in progress. A safety net for idle: the microphone
    /// must never stay open outside a dictation.
    public func ensureIdle() {
        controlQueue.async { [weak self] in
            guard let self, !self.isRecording else { return }
            self.halt()
        }
    }

    /// (Re)starts the engine for recording `generation`. Throws if it can't; returns without
    /// starting (or stops again) if that recording has ended in the meantime.
    private func startEngine(deviceUID: String?, generation: Int) throws {
        halt()
        let input = engine.inputNode
        try selectDevice(uid: deviceUID, on: input)

        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw AudioCaptureError.noInputDevice }
        guard let resampler = AudioResampler(inputFormat: format) else {
            throw AudioCaptureError.startFailed("Unsupported input format.")
        }

        let current = buffer.withLockUnchecked { state -> Bool in
            guard state.isRecording, state.generation == generation else { return false }
            state.resampler = resampler
            return true
        }
        guard current else { return }  // stopped or cancelled while preparing

        input.removeTap(onBus: 0)
        // ~21 ms at 48 kHz: responsive level meter without excess wakeups.
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] pcm, _ in
            self?.process(pcm)
        }

        do {
            engine.prepare()
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            logger.error("Engine start failed: \(error.localizedDescription, privacy: .public)")
            throw AudioCaptureError.startFailed(error.localizedDescription)
        }
        // A stop or cancel that arrived while the engine was starting: close the mic again.
        if !buffer.withLockUnchecked({ $0.isRecording && $0.generation == generation }) {
            halt()
        }
    }

    /// Stops recording and returns everything captured.
    ///
    /// The samples are taken (and recording marked finished) immediately; shutting the audio
    /// engine down, which can take tens of milliseconds or more with Bluetooth devices, happens
    /// afterwards on the control queue so transcription can start right away. Marking the
    /// buffer first also stops a pending configuration-change recovery from reopening the mic.
    public func stop() -> AudioSamples {
        let samples = buffer.withLockUnchecked { state -> [Float] in
            state.isRecording = false
            state.generation += 1
            state.resampler = nil
            let captured = state.samples
            state.samples = []
            return captured
        }
        controlQueue.async { [weak self] in self?.halt() }
        return AudioSamples(samples: samples)
    }

    /// Stops recording and discards the audio.
    public func cancel() {
        buffer.withLockUnchecked {
            $0.isRecording = false
            $0.generation += 1
            $0.resampler = nil
            $0.samples = []
        }
        controlQueue.async { [weak self] in self?.halt() }
    }

    /// A copy of the most recent `seconds` of audio (for the live preview). Copies only that
    /// window, and copies explicitly, so the recording buffer stays uniquely owned and the audio
    /// thread never has to duplicate it on its next append.
    public func recentSamples(seconds: Double) -> AudioSamples {
        let window = Int(seconds * Double(AudioSamples.sampleRate))
        return AudioSamples(samples: buffer.withLockUnchecked { state in
            let start = max(0, state.samples.count - window)
            return state.samples[start...].withUnsafeBufferPointer { Array($0) }
        })
    }

    /// Number of samples captured so far.
    public var sampleCount: Int { buffer.withLockUnchecked { $0.samples.count } }

    /// Samples captured after `offset` (for incremental analysis such as voice activity).
    public func samples(from offset: Int) -> [Float] {
        buffer.withLockUnchecked { state in
            guard offset < state.samples.count else { return [] }
            return Array(state.samples[max(0, offset)...])
        }
    }

    // MARK: - Private

    private func halt() {
        engine.inputNode.removeTap(onBus: 0)
        if engine.isRunning { engine.stop() }
    }

    private func process(_ pcm: AVAudioPCMBuffer) {
        let level: Float? = buffer.withLockUnchecked { state in
            guard state.isRecording, let resampler = state.resampler,
                let converted = try? resampler.convert(pcm)
            else { return nil }
            state.samples.append(contentsOf: converted)
            return Self.level(of: converted)
        }
        if let level { onLevel?(level) }
    }

    static func level(of samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0 }
        var sum: Float = 0
        for sample in samples { sum += sample * sample }
        let rms = (sum / Float(samples.count)).squareRoot()
        let decibels = 20 * log10(max(rms, 1e-7))
        // Map -55 dB…-5 dB to 0…1.
        return min(max((decibels + 55) / 50, 0), 1)
    }

    private func selectDevice(uid: String?, on input: AVAudioInputNode) throws {
        let target: AudioInputDevice?
        if let uid {
            guard let device = AudioDevices.device(withUID: uid) else {
                // Fall back to the system default rather than failing the dictation.
                logger.info("Preferred microphone unavailable; using system default")
                return try selectDevice(uid: nil, on: input)
            }
            target = device
        } else {
            target = AudioDevices.defaultInputDevice()
        }
        guard let target else { throw AudioCaptureError.noInputDevice }
        guard let unit = input.audioUnit else { return }
        // Re-selecting the current device makes the audio unit reconfigure; skip it.
        var currentID = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        if AudioUnitGetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &currentID, &size) == noErr,
            currentID == target.id
        {
            return
        }
        var deviceID = target.id
        let status = AudioUnitSetProperty(
            unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &deviceID,
            UInt32(MemoryLayout<AudioDeviceID>.size))
        if status != noErr {
            logger.error("Selecting input device failed: \(status, privacy: .public)")
            throw AudioCaptureError.deviceUnavailable(target.name)
        }
    }
}
