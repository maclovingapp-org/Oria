// Bridges swift-huggingface (downloads) and swift-transformers (tokenizers) to mlx-swift-lm's
// protocols. Hand-written equivalent of MLXHuggingFace's macros, which avoids macro trust
// prompts in Xcode / xcodebuild.

import Foundation
import HuggingFace
import MLXLMCommon
import Tokenizers

/// Downloads Hugging Face snapshots into Oria's own models folder (hub cache layout:
/// `<cache>/models--org--name/snapshots/<revision>/…`). Local-first: an existing snapshot is
/// used without touching the network, so cleanup works offline.
struct HubDownloader: MLXLMCommon.Downloader {
    let client: HubClient
    let allowNetwork: Bool

    init(cacheDirectory: URL, allowNetwork: Bool) {
        self.client = HubClient(cache: HubCache(cacheDirectory: cacheDirectory))
        self.allowNetwork = allowNetwork
    }

    func download(
        id: String, revision: String?, matching patterns: [String], useLatest: Bool,
        progressHandler: @Sendable @escaping (Progress) -> Void
    ) async throws -> URL {
        guard let repo = Repo.ID(rawValue: id) else {
            throw LanguageModelError.invalidRepository(id)
        }
        let revision = revision ?? "main"
        if let local = try? await client.downloadSnapshot(
            of: repo, revision: revision, matching: patterns, localFilesOnly: true)
        {
            return local
        }
        guard allowNetwork else { throw LanguageModelError.notDownloaded }
        return try await client.downloadSnapshot(
            of: repo, revision: revision, matching: patterns,
            progressHandler: { @MainActor progress in progressHandler(progress) })
    }
}

/// Adapts swift-transformers' tokenizer to `MLXLMCommon.Tokenizer`.
struct TokenizerBridge: MLXLMCommon.Tokenizer {
    let upstream: any Tokenizers.Tokenizer

    func encode(text: String, addSpecialTokens: Bool) -> [Int] {
        upstream.encode(text: text, addSpecialTokens: addSpecialTokens)
    }
    func decode(tokenIds: [Int], skipSpecialTokens: Bool) -> String {
        upstream.decode(tokens: tokenIds, skipSpecialTokens: skipSpecialTokens)
    }
    func convertTokenToId(_ token: String) -> Int? { upstream.convertTokenToId(token) }
    func convertIdToToken(_ id: Int) -> String? { upstream.convertIdToToken(id) }
    var bosToken: String? { upstream.bosToken }
    var eosToken: String? { upstream.eosToken }
    var unknownToken: String? { upstream.unknownToken }

    func applyChatTemplate(
        messages: [[String: any Sendable]], tools: [[String: any Sendable]]?,
        additionalContext: [String: any Sendable]?
    ) throws -> [Int] {
        do {
            return try upstream.applyChatTemplate(
                messages: messages, tools: tools, additionalContext: additionalContext)
        } catch Tokenizers.TokenizerError.missingChatTemplate {
            throw MLXLMCommon.TokenizerError.missingChatTemplate
        }
    }
}

struct TransformersTokenizerLoader: MLXLMCommon.TokenizerLoader {
    func load(from directory: URL) async throws -> any MLXLMCommon.Tokenizer {
        TokenizerBridge(upstream: try await AutoTokenizer.from(modelFolder: directory))
    }
}
