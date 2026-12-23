import Foundation
import OriaCohere
import OriaCore

/// Owns the active speech model. Exactly one model is kept loaded (warm) at a time.
public actor SpeechEngineHost {
    private let store: SpeechModelStore
    private var active: (any SpeechRecognitionProvider)?
    private var loading: (id: SpeechModelID, task: Task<any SpeechRecognitionProvider, Error>)?
    private let logger = OriaLog.logger(.stt)

    public init(store: SpeechModelStore) {
        self.store = store
    }

    public var loadedModel: SpeechModelID? { active?.modelID }

    /// Loads (or returns the already-loaded) provider for `id`, unloading any other model.
    @discardableResult
    public func provider(for id: SpeechModelID) async throws -> any SpeechRecognitionProvider {
        if let active, active.modelID == id { return active }
        if let loading, loading.id == id { return try await loading.task.value }

        let store = self.store
        let task = Task<any SpeechRecognitionProvider, Error> {
            let provider = try Self.makeProvider(id, store: store)
            try await provider.load()
            return provider
        }
        loading = (id, task)
        defer { if loading?.id == id { loading = nil } }

        let provider = try await task.value
        if let previous = active, previous.modelID != id {
            await previous.unload()
            logger.info("Unloaded \(previous.modelID.rawValue, privacy: .public)")
        }
        active = provider
        return provider
    }

    public func transcribe(_ audio: AudioSamples, with id: SpeechModelID, options: TranscriptionOptions = .init()) async throws -> Transcript {
        let provider = try await provider(for: id)
        return try await provider.transcribe(audio, options: options)
    }

    public func unloadAll() async {
        await active?.unload()
        active = nil
    }

    public static func makeProvider(_ id: SpeechModelID, store: SpeechModelStore) throws -> any SpeechRecognitionProvider {
        switch SpeechModelCatalog.descriptor(for: id).engine {
        case .parakeet:
            return try ParakeetProvider(modelID: id, speechModelsDirectory: store.directory)
        case .whisper:
            return try WhisperProvider(modelID: id, speechModelsDirectory: store.directory)
        case .cohere:
            return CohereProvider(speechModelsDirectory: store.directory)
        case .openAI:
            return CloudSpeechRecognizer(provider: .openAI, keys: store.keys)
        case .gemini:
            return CloudSpeechRecognizer(provider: .gemini, keys: store.keys)
        }
    }
}
