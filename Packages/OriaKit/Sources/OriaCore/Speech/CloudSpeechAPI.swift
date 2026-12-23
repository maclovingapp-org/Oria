import Foundation

/// A cloud speech-to-text provider. Opt-in: the user supplies their own API key, and the
/// recording is sent to the provider for transcription.
public enum CloudSpeechProvider: String, Codable, CaseIterable, Sendable, Identifiable {
    case openAI
    case gemini

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .openAI: "OpenAI"
        case .gemini: "Google"
        }
    }

    public var modelID: SpeechModelID {
        switch self {
        case .openAI: .openAITranscribe
        case .gemini: .geminiTranscribe
        }
    }

    /// The model name sent to the provider's API.
    public var apiModel: String {
        switch self {
        case .openAI: "gpt-transcribe"
        case .gemini: "gemini-3.5-transcribe"
        }
    }

    /// Where the user creates an API key.
    public var keyPageURL: URL {
        switch self {
        case .openAI: URL(string: "https://platform.openai.com/api-keys")!
        case .gemini: URL(string: "https://aistudio.google.com/apikey")!
        }
    }

    /// Recordings above this are rejected locally (both providers cap request size).
    public var maximumUploadBytes: Int {
        switch self {
        case .openAI: 25_000_000
        // 20 MB per request including base64's 33 % overhead.
        case .gemini: 14_500_000
        }
    }
}

/// Builds requests for, and reads responses from, the cloud speech APIs. Pure functions so the
/// wire format is unit-tested without a network.
public enum CloudSpeechAPI {
    public static let openAIEndpoint = URL(string: "https://api.openai.com/v1/audio/transcriptions")!
    public static let geminiEndpoint = URL(string: "https://generativelanguage.googleapis.com/v1beta/interactions")!

    /// 16-bit PCM mono WAV at 16 kHz.
    public static func wav(_ audio: AudioSamples) -> Data {
        let sampleRate = UInt32(AudioSamples.sampleRate)
        let dataSize = UInt32(audio.samples.count * 2)
        var data = Data(capacity: 44 + Int(dataSize))
        func append<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        data.append(contentsOf: Array("RIFF".utf8))
        append(UInt32(36) + dataSize)
        data.append(contentsOf: Array("WAVEfmt ".utf8))
        append(UInt32(16))  // fmt chunk size
        append(UInt16(1))  // PCM
        append(UInt16(1))  // mono
        append(sampleRate)
        append(sampleRate * 2)  // byte rate
        append(UInt16(2))  // block align
        append(UInt16(16))  // bits per sample
        data.append(contentsOf: Array("data".utf8))
        append(dataSize)
        for sample in audio.samples {
            let clamped = max(-1, min(1, sample))
            append(Int16((clamped * Float(Int16.max)).rounded()))
        }
        return data
    }

    /// Words worth biasing recognition toward (dictionary entries). The APIs reject keywords
    /// containing angle brackets or line breaks, so those are dropped.
    public static func sanitizedKeywords(_ terms: [String], limit: Int = 100) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for term in terms {
            let trimmed = term.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, trimmed.count <= 80,
                !trimmed.unicodeScalars.contains(where: { "<>\r\n".unicodeScalars.contains($0) }),
                seen.insert(trimmed.lowercased()).inserted
            else { continue }
            result.append(trimmed)
            if result.count == limit { break }
        }
        return result
    }

    public static func request(
        for provider: CloudSpeechProvider, apiKey: String, audio: AudioSamples, options: TranscriptionOptions
    ) -> URLRequest {
        switch provider {
        case .openAI: openAIRequest(apiKey: apiKey, audio: audio, options: options)
        case .gemini: geminiRequest(apiKey: apiKey, audio: audio, options: options)
        }
    }

    static func openAIRequest(apiKey: String, audio: AudioSamples, options: TranscriptionOptions) -> URLRequest {
        let boundary = "oria-\(UUID().uuidString)"
        var body = Data()
        func field(_ name: String, _ value: String) {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8))
        }
        field("model", CloudSpeechProvider.openAI.apiModel)
        field("response_format", "json")
        if let language = options.languageCode { field("language", language) }
        for keyword in sanitizedKeywords(options.vocabulary) { field("keywords[]", keyword) }
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"dictation.wav\"\r\nContent-Type: audio/wav\r\n\r\n".utf8))
        body.append(wav(audio))
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))

        var request = URLRequest(url: openAIEndpoint)
        request.httpMethod = "POST"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        return request
    }

    static func geminiRequest(apiKey: String, audio: AudioSamples, options: TranscriptionOptions) -> URLRequest {
        var instruction = "Transcribe this dictation exactly as spoken, with punctuation. Reply with the transcript only."
        if let language = options.languageCode,
            let name = Locale(identifier: "en").localizedString(forLanguageCode: language)
        {
            instruction += " The speech is in \(name)."
        }
        let keywords = sanitizedKeywords(options.vocabulary)
        if !keywords.isEmpty {
            instruction += " Spell these terms exactly like this when they occur: \(keywords.joined(separator: ", "))."
        }
        let payload: [String: Any] = [
            "model": "models/\(CloudSpeechProvider.gemini.apiModel)",
            "input": [
                ["type": "text", "text": instruction],
                ["type": "audio", "data": wav(audio).base64EncodedString(), "mime_type": "audio/wav"],
            ],
        ]
        var request = URLRequest(url: geminiEndpoint)
        request.httpMethod = "POST"
        request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: payload)
        return request
    }

    public enum ResponseError: Error, Equatable, Sendable {
        case invalidKey
        case rateLimited
        case server(status: Int, message: String?)
        case unreadable
    }

    /// Reads the transcript from a provider response, or the provider's error.
    public static func transcript(from data: Data, status: Int, provider: CloudSpeechProvider) throws(ResponseError) -> String {
        let json = try? JSONSerialization.jsonObject(with: data)
        guard (200..<300).contains(status) else {
            let message = errorMessage(in: json)
            switch status {
            case 401, 403: throw .invalidKey
            case 400 where message?.localizedCaseInsensitiveContains("api key") == true: throw .invalidKey
            case 429: throw .rateLimited
            default: throw .server(status: status, message: message)
            }
        }
        guard let object = json as? [String: Any] else { throw .unreadable }
        switch provider {
        case .openAI:
            guard let text = object["text"] as? String else { throw .unreadable }
            return text.trimmingCharacters(in: .whitespacesAndNewlines)
        case .gemini:
            if let text = object["output_text"] as? String {
                return text.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            // REST layout: steps[] → (type "model_output") → content[] → text parts.
            let steps = object["steps"] as? [[String: Any]] ?? object["outputs"] as? [[String: Any]] ?? []
            let texts = steps
                .filter { ($0["type"] as? String).map { $0 == "model_output" } ?? true }
                .flatMap { $0["content"] as? [[String: Any]] ?? [$0] }
                .filter { ($0["type"] as? String) == "text" }
                .compactMap { $0["text"] as? String }
            guard !texts.isEmpty else { throw .unreadable }
            return texts.joined().trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    static func errorMessage(in json: Any?) -> String? {
        guard let object = json as? [String: Any] else { return nil }
        if let error = object["error"] as? [String: Any] { return error["message"] as? String }
        return object["message"] as? String
    }
}
