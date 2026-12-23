import Foundation
import Testing
@testable import OriaCore

@Suite("Cloud speech API")
struct CloudSpeechAPITests {
    @Test func wavHeaderAndSamples() {
        let audio = AudioSamples(samples: [0, 1, -1, 0.5])
        let wav = CloudSpeechAPI.wav(audio)
        #expect(wav.count == 44 + 8)
        #expect(String(decoding: wav[0..<4], as: UTF8.self) == "RIFF")
        #expect(String(decoding: wav[8..<16], as: UTF8.self) == "WAVEfmt ")
        func uint32(_ offset: Int) -> UInt32 { wav[offset..<offset + 4].enumerated().reduce(0) { $0 | UInt32($1.element) << (8 * $1.offset) } }
        func int16(_ offset: Int) -> Int16 { Int16(bitPattern: UInt16(wav[offset]) | UInt16(wav[offset + 1]) << 8) }
        #expect(uint32(24) == 16_000)
        #expect(uint32(40) == 8)
        #expect(int16(44) == 0)
        #expect(int16(46) == Int16.max)
        #expect(int16(48) == -Int16.max)
    }

    @Test func keywordsDropUnsafeAndDuplicateTerms() {
        let terms = ["Supabase", "supabase", "  Next.js ", "a<b", "line\nbreak", ""]
        #expect(CloudSpeechAPI.sanitizedKeywords(terms) == ["Supabase", "Next.js"])
    }

    @Test func openAIRequestIsMultipartWithModelAndKeywords() throws {
        let request = CloudSpeechAPI.request(
            for: .openAI, apiKey: "sk-test", audio: AudioSamples(samples: [0, 0]),
            options: TranscriptionOptions(languageCode: "de", vocabulary: ["Oria"]))
        #expect(request.url == CloudSpeechAPI.openAIEndpoint)
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer sk-test")
        #expect(request.value(forHTTPHeaderField: "Content-Type")?.hasPrefix("multipart/form-data; boundary=") == true)
        let body = String(decoding: try #require(request.httpBody), as: UTF8.self)
        #expect(body.contains("name=\"model\"\r\n\r\ngpt-transcribe\r\n"))
        #expect(body.contains("name=\"language\"\r\n\r\nde\r\n"))
        #expect(body.contains("name=\"keywords[]\"\r\n\r\nOria\r\n"))
        #expect(body.contains("filename=\"dictation.wav\""))
    }

    @Test func geminiRequestSendsInlineAudio() throws {
        let request = CloudSpeechAPI.request(
            for: .gemini, apiKey: "g-test", audio: AudioSamples(samples: [0, 0]), options: TranscriptionOptions())
        #expect(request.url == CloudSpeechAPI.geminiEndpoint)
        #expect(request.value(forHTTPHeaderField: "x-goog-api-key") == "g-test")
        let body = try #require(request.httpBody)
        let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(json["model"] as? String == "models/gemini-3.5-transcribe")
        let input = try #require(json["input"] as? [[String: Any]])
        #expect(input.last?["type"] as? String == "audio")
        #expect(input.last?["mime_type"] as? String == "audio/wav")
    }

    @Test func parsesOpenAIResponse() throws {
        let data = Data(#"{"text":" Hello there. ","usage":{}}"#.utf8)
        #expect(try CloudSpeechAPI.transcript(from: data, status: 200, provider: .openAI) == "Hello there.")
    }

    @Test func parsesGeminiStepsResponse() throws {
        let data = Data(#"{"steps":[{"type":"user_input","content":[{"type":"text","text":"ignored"}]},{"type":"model_output","content":[{"type":"text","text":"Hallo Welt."}]}]}"#.utf8)
        #expect(try CloudSpeechAPI.transcript(from: data, status: 200, provider: .gemini) == "Hallo Welt.")
        let flat = Data(#"{"output_text":"Hi."}"#.utf8)
        #expect(try CloudSpeechAPI.transcript(from: flat, status: 200, provider: .gemini) == "Hi.")
    }

    @Test func mapsErrors() {
        #expect(throws: CloudSpeechAPI.ResponseError.invalidKey) {
            try CloudSpeechAPI.transcript(from: Data(#"{"error":{"message":"bad"}}"#.utf8), status: 401, provider: .openAI)
        }
        #expect(throws: CloudSpeechAPI.ResponseError.invalidKey) {
            try CloudSpeechAPI.transcript(from: Data(#"{"error":{"message":"API key not valid."}}"#.utf8), status: 400, provider: .gemini)
        }
        #expect(throws: CloudSpeechAPI.ResponseError.rateLimited) {
            try CloudSpeechAPI.transcript(from: Data(), status: 429, provider: .gemini)
        }
        #expect(throws: CloudSpeechAPI.ResponseError.server(status: 500, message: "boom")) {
            try CloudSpeechAPI.transcript(from: Data(#"{"error":{"message":"boom"}}"#.utf8), status: 500, provider: .openAI)
        }
    }
}

@Suite("Speech model catalog")
struct SpeechCatalogTests {
    @Test func cloudModelsAreSeparateFromLocal() {
        #expect(SpeechModelCatalog.cloud.map(\.id) == [.openAITranscribe, .geminiTranscribe])
        #expect(SpeechModelCatalog.local.allSatisfy { !$0.engine.isCloud })
        #expect(SpeechModelCatalog.local.first?.id == SpeechModelCatalog.defaultModel)
        #expect(SpeechModelCatalog.isAvailable(.cohereTranscribe))
    }

    @Test func onlyParakeetIsTrustedOnSilence() {
        #expect(!SpeechEngineKind.parakeet.hallucinatesOnSilence)
        #expect(SpeechEngineKind.whisper.hallucinatesOnSilence)
        #expect(SpeechEngineKind.cohere.hallucinatesOnSilence)
        #expect(SpeechEngineKind.openAI.hallucinatesOnSilence)
    }

    @Test func cohereLanguageFallsBackToMacThenEnglish() {
        #expect(DictationLanguages.cohereLanguage(chosen: "ja", preferred: ["de-DE"]) == "ja")
        #expect(DictationLanguages.cohereLanguage(chosen: "sv", preferred: ["de-DE"]) == "de")
        #expect(DictationLanguages.cohereLanguage(chosen: nil, preferred: ["zh-Hans-CN", "en"]) == "zh")
        #expect(DictationLanguages.cohereLanguage(chosen: nil, preferred: ["sv-SE"]) == "en")
    }
}

@Suite("Model updates")
struct ModelUpdateTests {
    @Test func fingerprintIgnoresDocumentationAndOrder() {
        let a = [
            PublishedFile(path: "model.safetensors", oid: "git1", lfs: .init(oid: "sha-a")),
            PublishedFile(path: "config.json", oid: "c1"),
            PublishedFile(path: "README.md", oid: "r1"),
        ]
        let b = [
            PublishedFile(path: "config.json", oid: "c1"),
            PublishedFile(path: "README.md", oid: "r2"),
            PublishedFile(path: "docs", type: "directory", oid: "d"),
            PublishedFile(path: "model.safetensors", oid: "git2", lfs: .init(oid: "sha-a")),
        ]
        #expect(ModelFingerprint.of(a) == ModelFingerprint.of(b))
        let changed = [PublishedFile(path: "config.json", oid: "c2")] + a.dropFirst(2)
        #expect(ModelFingerprint.of(changed) != ModelFingerprint.of(a))
    }

    @Test func manifestRoundTrips() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("oria-manifest-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let entry = ModelManifest.Entry(fingerprint: "abc", revision: "123", installedAt: Date(timeIntervalSince1970: 1_000), lastChecked: nil)
        try ModelManifest(entries: ["parakeet-tdt-0.6b-v2": entry]).save(to: url)
        #expect(ModelManifest.load(from: url).entries["parakeet-tdt-0.6b-v2"] == entry)
        #expect(ModelManifest.load(from: url.appendingPathExtension("missing")).entries.isEmpty)
    }

    @Test func checksAtMostDaily() {
        let now = Date()
        #expect(ModelUpdateSchedule.isDue(lastChecked: nil, now: now))
        #expect(!ModelUpdateSchedule.isDue(lastChecked: now.addingTimeInterval(-3_600), now: now))
        #expect(ModelUpdateSchedule.isDue(lastChecked: now.addingTimeInterval(-90_000), now: now))
    }

    @Test func autoUpdateDefaultsOnForOldSettings() throws {
        let decoded = try JSONDecoder().decode(OriaSettings.self, from: Data("{}".utf8))
        #expect(decoded.autoUpdateModels)
    }
}
