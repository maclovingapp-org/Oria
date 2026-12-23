# Third-Party Notices and License Review

Last reviewed: 2026-09-30. This is an engineering review, not legal advice. Items marked **Risk** carry licence terms that rule them out or need a decision before use.

Oria's own code: GPL-3.0 (see LICENSE). © 2026 Macloving, a Space Cherries LLC product.

The app ships `App/Resources/Acknowledgements.txt`, which holds the full license and NOTICE texts of every package linked into the binary. `Scripts/collect-licenses.sh` regenerates it from the resolved packages. Re-run it whenever dependencies change.

## Code dependencies (linked into Oria.app)

| Dependency | Version | License | Source | Distribution implications |
|---|---|---|---|---|
| FluidAudio | 0.17.4 (exact) | Apache-2.0 | https://github.com/FluidInference/FluidAudio | Include the license and keep copyright notices. It vendors fastcluster (BSD-2-Clause), a VBx port (Apache-2.0) and TTS G2P code (Apache/MIT/BSD). All texts are in Acknowledgements.txt. |
| ↳ NemoTextProcessing.xcframework | — | Apache-2.0 + NOTICE | FluidInference/text-processing-rs | **Not linked.** Oria disables it via the FluidAudio package trait (`traits: []`), because it only serves TTS and inverse text normalization. |
| WhisperKit (argmax-oss-swift) | 1.1.0 (exact) | MIT + NOTICES | https://github.com/argmaxinc/argmax-oss-swift | Include the MIT text and its NOTICES (the vendored swift-transformers Hub/Tokenizers code is Apache-2.0). Both are in Acknowledgements.txt. |
| MaclovingKit | 1.0.0 | MIT | https://github.com/maclovingapp-org/macloving-kit | About window, onboarding and updates. Include the MIT text. |
| Sparkle | 2.10.0 (exact) | MIT, plus bsdiff (BSD-2), sais-lite (MIT), ed25519 (zlib), SUSignatureVerifier (BSD-2) | https://github.com/sparkle-project/Sparkle | Ship Sparkle's full LICENSE (in Acknowledgements.txt). It's active only in Developer ID builds with a feed URL, and it's incompatible with the Mac App Store. |
| mlx-swift | 0.31.6 | MIT | https://github.com/ml-explore/mlx-swift | Include the MIT text and vendored notices: PocketFFT (BSD-3), metal-cpp (Apache-2.0), fmt (MIT), nlohmann/json (MIT). These are in its ACKNOWLEDGMENTS. |
| mlx-swift-lm | 3.31.4 (exact) | MIT | https://github.com/ml-explore/mlx-swift-lm | Include the MIT text. The `MLXGuidedGeneration` product (xgrammar) is **not** linked. |
| swift-transformers | 1.3.4 | Apache-2.0 | https://github.com/huggingface/swift-transformers | Include the license. |
| swift-huggingface | 0.11.0 | Apache-2.0 | https://github.com/huggingface/swift-huggingface | Include the license. The optional Xet trait (swift-nio) is off. |
| swift-jinja | 2.5.1 | Apache-2.0 | https://github.com/huggingface/swift-jinja | Include the license. |
| swift-crypto | 4.5.2 | Apache-2.0 + NOTICE | https://github.com/apple/swift-crypto | Reproduce NOTICE.txt (done in Acknowledgements.txt). |
| swift-asn1 | 1.7.3 | Apache-2.0 + NOTICE | https://github.com/apple/swift-asn1 | Reproduce NOTICE.txt (done). |
| swift-collections | 1.7.1 | Apache-2.0 (with runtime library exception) | https://github.com/apple/swift-collections | Include the license. |
| swift-numerics | 1.1.1 | Apache-2.0 | https://github.com/apple/swift-numerics | Include the license. |
| EventSource | 1.5.1 | MIT | https://github.com/mattt/EventSource | Include the license. |
| yyjson | 0.12.0 | MIT | https://github.com/ibireme/yyjson | Include the license. |
| speech-swift (Cohere Transcribe code only, vendored) | a57702e (2026-10-30) | Apache-2.0; portions MIT (mlx-audio-swift) | https://github.com/soniqo/speech-swift | Seven source files plus its SentencePiece reader are copied into `Packages/OriaKit/Sources/OriaCohere/Vendored` and modified (headers say so). The package itself needs macOS 15, so it isn't a dependency. License text in Acknowledgements.txt. |
| swift-syntax, swift-argument-parser | 603.0.2, 1.8.2 | Apache-2.0 | apple/* | Build-time only (macros and CLI). Not shipped in the app. |

Apple frameworks used (SwiftUI, AppKit, AVFoundation, Core ML, Foundation Models, ServiceManagement, SQLite) are system components and carry no redistribution obligations. The Foundation Models framework has Apple's [acceptable-use requirements](https://developer.apple.com/apple-intelligence/acceptable-use-requirements-for-the-foundation-models-framework/). Dictation cleanup complies with them. Oria uses only the **on-device** system model, never Private Cloud Compute.

## Fonts (bundled)

| Font | Version | License | Source | Distribution implications |
|---|---|---|---|---|
| Space Grotesk (Light, Regular, Medium, SemiBold, Bold) | 1.100 | SIL OFL 1.1 | https://fonts.google.com/specimen/Space+Grotesk (Florian Karsten; © Google Inc. & Colophon Foundry) | Ship the copyright notice and license with the fonts: `App/Resources/Fonts/OFL.txt`, also reproduced in Acknowledgements.txt. The fonts may not be sold on their own. Renaming is required only for modified versions. |

## Models (downloaded at runtime, never bundled)

Oria downloads weights from their publishers' Hugging Face repositories when the user chooses to install them. Oria does not redistribute weights from its own infrastructure, so the redistribution obligations below apply only if that changes. Attribution appears in Acknowledgements.txt either way.

| Model | Offered as | License | Source | Notes |
|---|---|---|---|---|
| Parakeet TDT 0.6B v2 (Core ML) | Oria Balanced (default) | CC-BY-4.0 (NVIDIA) | FluidInference/parakeet-tdt-0.6b-v2-coreml ← nvidia/parakeet-tdt-0.6b-v2 | Credit NVIDIA and note the modification (Core ML conversion and quantization). Oria may not add terms or DRM restricting the weights. |
| Parakeet Ultra (Core ML) | Oria Accurate | CC-BY-4.0 | FluidInference/parakeet-ultra-coreml ← moondream/parakeet-ultra ← nvidia/parakeet-tdt-0.6b-v3 | Credit both Moondream (M87 Labs) and NVIDIA. |
| Parakeet TDT 0.6B v3 (Core ML) | Advanced only | CC-BY-4.0 | FluidInference/parakeet-tdt-0.6b-v3-coreml | As above. |
| Whisper large-v3-turbo (WhisperKit Core ML, 626 MB) | Whisper Multilingual | MIT (OpenAI weights; Argmax conversion) | argmaxinc/whisperkit-coreml ← openai/whisper-large-v3-turbo | Include the MIT notices for OpenAI and Argmax. The tokenizer is fetched from openai/whisper-large-v3 at install time. |
| Qwen3-4B-Instruct-2507 (MLX 4-bit) | Oria Writer (optional) | Apache-2.0 | mlx-community/Qwen3-4B-Instruct-2507-4bit ← Qwen/Qwen3-4B-Instruct-2507 | Latest revision (tested at `50d42775…`). The weights' SHA-256 is verified after every download and update. |
| Cohere Transcribe 03-2026 (MLX 5-bit) | Oria Global | Apache-2.0 | aufklarer/Cohere-Transcribe-2B-MLX-5bit ← CohereLabs/cohere-transcribe-03-2026 | Credit Cohere Labs. Avoid the community Core ML INT8 repackage, which lists CC-BY-NC-4.0. |

**Pinning:** FluidAudio downloads Parakeet from each repository's `main` branch; Oria pins the FluidAudio version but not the model revision. Record the commit SHA at release time, or add revision pinning to FluidAudio's downloader.

## Models evaluated and not offered

| Model | Reason |
|---|---|
| Qwen2.5-3B-Instruct | **Risk:** under the Qwen RESEARCH license, which allows non-commercial use only. Not offered. |
| Parakeet Unified EN 0.6B | **Risk:** the Core ML card says CC-BY-4.0, but the upstream `nvidia/parakeet-unified-en-0.6b` is under the NVIDIA Open Model License, which carries notice and guardrail obligations. Not used. |
| Parakeet TDT-CTC 110M | Returned empty transcripts on macOS 27 (also in FluidAudio's own CLI). Removed until fixed upstream. |
| Gemma 3 | Gemma Terms of Use would have to be passed through Oria's EULA. Gemma 4 (Apache-2.0) would be the Google option if needed. |
| Llama 3.2 | Requires "Built with Llama" branding and a Notice file, and scored below Qwen3-4B. |

## Open issue

- **Mostly resolved (2026-10-12):** FluidAudio bundles LuxTTS G2P data (`luxtts_en_us_lexicon.tsv.zz`, about 1 MB) that its documentation describes as harvested from espeak-ng (GPL-3.0) output. Oria never uses TTS, so the build removes `FluidAudio_FluidAudio.bundle` before signing (a post-build phase in `project.yml`). Only FluidAudio's TTS code reads that bundle (`LuxTtsG2p.swift`). Remaining low risk: FluidAudio's TTS *code*, including its port of espeak rules, is still compiled into the binary, although Oria never calls it. Asking FluidInference about the provenance, or for a package trait that excludes TTS, would close it.

## Reference only

VoiceInk (GPL-3.0) was examined for product comparison only. No code was copied.

## Cloud speech services (optional, user's own API key)

Oria offers OpenAI (`gpt-transcribe`) and Google Gemini (`gemini-3.5-transcribe`) speech recognition.
Nothing is bundled: the user signs up with the provider, accepts its terms and pays it
directly, and Oria sends the recording with the user's key. Anthropic's API has no speech-to-text, so
Claude isn't offered. Privacy wording must say that audio leaves the Mac when one of these is chosen.

