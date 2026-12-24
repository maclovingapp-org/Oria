// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "OriaKit",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "OriaCore", targets: ["OriaCore"]),
        .library(name: "OriaEngines", targets: ["OriaEngines"]),
        .library(name: "OriaLLM", targets: ["OriaLLM"]),
        .executable(name: "oria-bench", targets: ["oria-bench"]),
    ],
    dependencies: [
        // `traits: []` drops FluidAudio's optional NeMo text-normalization binary, which
        // Oria doesn't use (it serves TTS / inverse text normalization).
        .package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.17.4", traits: []),
        .package(url: "https://github.com/ml-explore/mlx-swift-lm", exact: "3.31.4"),
        // Cohere Transcribe's MLX code uses MLX directly (same version mlx-swift-lm resolves).
        .package(url: "https://github.com/ml-explore/mlx-swift", exact: "0.31.6"),
        // WhisperKit (repository renamed to argmax-oss-swift) for multilingual dictation.
        .package(url: "https://github.com/argmaxinc/argmax-oss-swift", exact: "1.1.0"),
        .package(url: "https://github.com/huggingface/swift-huggingface", from: "0.11.0"),
        .package(url: "https://github.com/huggingface/swift-transformers", from: "1.3.4"),
    ],
    targets: [
        // Pure logic: text processing, modes, prompts, vocabulary, history, settings, state machine.
        // No AppKit, no ML frameworks — fast to test.
        .target(name: "OriaCore"),
        // Cohere Transcribe on MLX: code vendored from soniqo/speech-swift (Apache-2.0), which
        // itself needs macOS 15. Like OriaLLM, it must be built with xcodebuild to run (Metal).
        .target(
            name: "OriaCohere",
            dependencies: [
                "OriaCore",
                .product(name: "MLX", package: "mlx-swift"),
                .product(name: "MLXNN", package: "mlx-swift"),
                .product(name: "MLXFast", package: "mlx-swift"),
                .product(name: "MLXFFT", package: "mlx-swift"),
                .product(name: "HuggingFace", package: "swift-huggingface"),
            ],
            exclude: ["Vendored/LICENSE-speech-swift.txt"]
        ),
        // Engines: audio capture, speech recognition (local and cloud), Apple Foundation Models
        // cleanup, model management and updates.
        .target(
            name: "OriaEngines",
            dependencies: [
                "OriaCore",
                "OriaCohere",
                .product(name: "HuggingFace", package: "swift-huggingface"),
                .product(name: "FluidAudio", package: "FluidAudio"),
                .product(name: "WhisperKit", package: "argmax-oss-swift"),
            ]
        ),
        // Local LLM cleanup on MLX (GPU). MLX needs its Metal library, so anything that runs
        // these models must be built with xcodebuild rather than `swift build`.
        .target(
            name: "OriaLLM",
            dependencies: [
                "OriaCore",
                .product(name: "MLXLLM", package: "mlx-swift-lm"),
                .product(name: "MLXLMCommon", package: "mlx-swift-lm"),
                .product(name: "HuggingFace", package: "swift-huggingface"),
                .product(name: "Tokenizers", package: "swift-transformers"),
            ]
        ),
        // Developer-only benchmark utility (STT + cleanup). Not shipped in the app.
        .executableTarget(
            name: "oria-bench",
            dependencies: ["OriaCore", "OriaEngines", "OriaLLM"]
        ),
        .testTarget(name: "OriaCoreTests", dependencies: ["OriaCore"]),
        // Parsing only: MLX itself can't run under `swift test`.
        .testTarget(name: "OriaCohereTests", dependencies: ["OriaCohere"]),
    ]
)
