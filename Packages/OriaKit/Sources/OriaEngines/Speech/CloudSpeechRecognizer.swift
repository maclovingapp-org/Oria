import Foundation
import OriaCore
import Security

/// The user's cloud API keys, kept in the login keychain (never in settings or logs).
public struct APIKeyStore: Sendable {
    public static let standard = APIKeyStore(service: "com.macloving.oria.api-keys")

    let service: String

    public init(service: String) {
        self.service = service
    }

    private func query(_ provider: CloudSpeechProvider) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: provider.rawValue,
        ]
    }

    public func key(for provider: CloudSpeechProvider) -> String? {
        var query = query(provider)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
            let data = result as? Data, let key = String(data: data, encoding: .utf8), !key.isEmpty
        else { return nil }
        return key
    }

    /// Asks only whether the item exists; the key itself stays in the keychain.
    public func hasKey(for provider: CloudSpeechProvider) -> Bool {
        var query = query(provider)
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        return SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
    }

    public func setKey(_ key: String, for provider: CloudSpeechProvider) throws {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return try removeKey(for: provider) }
        let data = Data(trimmed.utf8)
        let status = SecItemUpdate(query(provider) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var item = query(provider)
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            item[kSecAttrLabel as String] = "Oria \(provider.displayName) API key"
            let added = SecItemAdd(item as CFDictionary, nil)
            guard added == errSecSuccess else { throw KeychainError(status: added) }
        } else if status != errSecSuccess {
            throw KeychainError(status: status)
        }
    }

    public func removeKey(for provider: CloudSpeechProvider) throws {
        let status = SecItemDelete(query(provider) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError(status: status) }
    }

    public struct KeychainError: Error, LocalizedError {
        let status: OSStatus
        public var errorDescription: String? {
            let message = SecCopyErrorMessageString(status, nil) as String? ?? "error \(status)"
            return "The key couldn’t be saved in the keychain (\(message))."
        }
    }
}

/// Speech recognition by a cloud provider (OpenAI or Gemini) with the user's own API key.
/// Nothing is loaded locally; each dictation is one HTTPS request.
public actor CloudSpeechRecognizer: SpeechRecognitionProvider {
    public nonisolated let modelID: SpeechModelID
    let provider: CloudSpeechProvider
    private let keys: APIKeyStore
    private let session: URLSession
    private let logger = OriaLog.logger(.stt)

    public init(provider: CloudSpeechProvider, keys: APIKeyStore = .standard, session: URLSession? = nil) {
        self.provider = provider
        self.modelID = provider.modelID
        self.keys = keys
        self.session = session ?? {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = 30
            configuration.timeoutIntervalForResource = 90
            configuration.waitsForConnectivity = false
            configuration.urlCache = nil
            return URLSession(configuration: configuration)
        }()
    }

    public var isLoaded: Bool { true }

    public func load() async throws {
        guard keys.hasKey(for: provider) else { throw SpeechRecognitionError.missingAPIKey(provider) }
    }

    public func transcribe(_ audio: AudioSamples, options: TranscriptionOptions) async throws -> Transcript {
        guard let key = keys.key(for: provider) else { throw SpeechRecognitionError.missingAPIKey(provider) }
        guard audio.duration >= 0.15 else { throw SpeechRecognitionError.audioTooShort }
        guard audio.samples.count * 2 + 1_000 <= provider.maximumUploadBytes else {
            throw SpeechRecognitionError.cloudUnavailable("This recording is too long to send to \(provider.displayName).")
        }
        let request = CloudSpeechAPI.request(
            for: provider, apiKey: key, audio: audio.padded(toMinimumDuration: 0.5), options: options)
        let started = Date()
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            logger.error("\(self.provider.rawValue, privacy: .public) request failed: \(error.localizedDescription, privacy: .public)")
            throw SpeechRecognitionError.cloudUnavailable("Couldn’t reach \(provider.displayName). \(error.localizedDescription)")
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        do {
            let text = try CloudSpeechAPI.transcript(from: data, status: status, provider: provider)
            return Transcript(
                text: text, confidence: nil, audioDuration: audio.duration,
                processingTime: Date().timeIntervalSince(started), modelID: modelID)
        } catch {
            logger.error("\(self.provider.rawValue, privacy: .public) returned \(status): \(String(describing: error), privacy: .public)")
            switch error {
            case .invalidKey:
                throw SpeechRecognitionError.cloudUnavailable("\(provider.displayName) didn’t accept your API key. Check it in Settings › Models.")
            case .rateLimited:
                throw SpeechRecognitionError.cloudUnavailable("\(provider.displayName) is limiting requests or your account is out of credit.")
            case .server(let status, let message):
                throw SpeechRecognitionError.cloudUnavailable("\(provider.displayName) returned an error (\(status))\(message.map { ": \($0)" } ?? ".")")
            case .unreadable:
                throw SpeechRecognitionError.cloudUnavailable("\(provider.displayName) sent a response Oria couldn’t read.")
            }
        }
    }

    public func unload() async {}
}
