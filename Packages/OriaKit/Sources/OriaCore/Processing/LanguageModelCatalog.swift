import Foundation

/// Downloadable local language models used for AI cleanup.
public enum LanguageModelID: String, Codable, CaseIterable, Sendable, Identifiable {
    case qwen3_4b = "qwen3-4b-instruct-2507-4bit"

    public var id: String { rawValue }
}

public struct LanguageModelDescriptor: Sendable, Hashable, Identifiable {
    public let id: LanguageModelID
    public let friendlyName: String
    public let summary: String
    public let technicalName: String
    /// Hugging Face repository the weights are downloaded from.
    public let repository: String
    /// The revision Oria was tested with. New installs download the latest version and
    /// installed copies follow it (see `ModelUpdates`); this remains the fallback.
    public let revision: String
    public let approximateDownloadBytes: Int64
    /// Approximate resident memory while loaded.
    public let approximateMemoryBytes: Int64
    public let license: String
    /// Chat-template flags (e.g. disabling Qwen3 "thinking").
    public let disablesThinking: Bool
}

public enum LanguageModelCatalog {
    public static let all: [LanguageModelDescriptor] = [
        LanguageModelDescriptor(
            id: .qwen3_4b,
            friendlyName: "Oria Writer",
            summary: "Fast, high-quality on-device cleanup. Resolves self-corrections and keeps technical terms.",
            technicalName: "Qwen3 4B Instruct 2507 (MLX 4-bit)",
            repository: "mlx-community/Qwen3-4B-Instruct-2507-4bit",
            revision: "50d427756c6b1b2fe0c0a10f67fbda1fc8e82c1b",
            approximateDownloadBytes: 2_260_000_000,
            approximateMemoryBytes: 3_200_000_000,
            license: "Apache-2.0",
            disablesThinking: true
        )
    ]

    public static let defaultModel: LanguageModelID = .qwen3_4b

    public static func descriptor(for id: LanguageModelID) -> LanguageModelDescriptor {
        all.first { $0.id == id } ?? all[0]
    }
}
