# Working on Oria

## What works today

- **Push-to-talk or toggle** on a global shortcut. The default is holding Right ⌥; fn, ⌥Space, ⌃Space and custom combinations are also available. Esc cancels.
- **Local speech recognition** with NVIDIA Parakeet on the Neural Engine, via FluidAudio. A typical dictation transcribes in 40–80 ms. An optional Whisper model (WhisperKit) adds 99 languages with automatic detection, at about 0.7 s per dictation. Oria Global (Cohere Transcribe 2B on MLX) covers 14 languages, including Chinese, Japanese, Korean and Arabic, with the language chosen in Settings.
- **Optional cloud speech recognition:** OpenAI `gpt-transcribe` or Google `gemini-3.5-transcribe`, with your own API key (stored in the keychain). Choosing one asks for confirmation; if the service can't be reached, Oria transcribes with a downloaded local model instead. Your dictionary terms are sent as spelling hints.
- **Models stay current:** Oria checks each downloaded model against its publisher's latest version once a day and installs newer ones in the background, swapping only after the new files verify (Settings › Models › Updates).
- **Local AI cleanup** removes fillers and false starts, resolves self-corrections ("Thursday… actually Friday"), adds punctuation, and writes times as "3:00". The engine is chosen automatically: Oria Writer (Qwen3 4B on MLX, about 240 ms), then Apple Intelligence on macOS 26+, then rules only.
- **Modes:** Natural, Verbatim, Professional, Message and Developer. Developer mode writes `SpeechRecognitionManager` rather than "speech recognition manager".
- **App-aware:** built-in modes per app (Mail → Professional, Slack → Message, Xcode/Cursor/Terminal → Developer), your own per-app rules, and exclusions. Password managers are excluded, and password fields are always refused.
- **Text insertion everywhere:** Accessibility insertion in native fields (undoable, clipboard untouched), otherwise paste with your clipboard restored. Spacing and capitalization adapt to the text around the cursor.
- **Voice editing:** select text, hold ⇧ with your shortcut, and say "make this shorter", "fix the grammar" or "turn this into bullet points". Oria Writer or Apple Intelligence rewrites the selection in place.
- **Auto-stop (toggle mode, optional):** Silero voice activity detection stops recording 2, 3 or 5 s after you finish speaking. VAD also skips recognition when nothing was said.
- **Learns your spellings (opt-in):** fix a name Oria typed ("Super Base" → "Supabase") and it offers to add it to your dictionary.
- **Mode shortcuts:** ⌃⌥1–5.
- **Spoken commands:** "new line", "new paragraph", "bullet point", "comma", "question mark", "open/close parenthesis", "scratch that".
- **Snippets (voice shortcuts):** say "my calendar link" or "my address" to insert saved text exactly, on its own or mid-sentence. The AI can't reword a snippet: it's swapped for a placeholder during cleanup.
- **Custom dictionary** with automatic variants ("next js" → Next.js), spoken forms, replacements, and import/export.
- **Local history** with search, filters, copy, re-insert and delete. Audio retention is optional and off by default.
- **Onboarding, Settings, model management** (download with progress, delete, checksum verification, disk-space checks, automatic updates) and diagnostics.
- A floating recording pill with a live waveform and a live transcription preview.

## Requirements

- An Apple silicon Mac running macOS 14 or later. Apple Intelligence cleanup needs macOS 26+.
- **Microphone** permission, to hear you.
- **Accessibility** permission, to type into other apps and detect the shortcut.
- Disk space for models:
  - about 0.5 GB for Oria Balanced (speech);
  - an optional 2.3 GB for Oria Writer (cleanup), which uses about 3.2 GB of RAM while loaded and unloads when idle.

## Building

```bash
brew install xcodegen
Scripts/build.sh            # Debug build → build/DerivedData/Build/Products/Debug/Oria.app
Scripts/build.sh Release
Scripts/install.sh          # Release build → /Applications/Oria.app, relaunched from there
```

- **Opening in Xcode:** run `xcodegen generate`, then open `Oria.xcodeproj`. Xcode asks once to "Trust & Enable" the MLX package plugin and macros.
- **Installing:** `Scripts/install.sh` builds Release, replaces `/Applications/Oria.app` and relaunches it from there. Use it for every update so the app always runs from Applications.
- **Versioning:** every build, from the scripts or Xcode, gets the next build number. The Oria scheme's pre-action (`Scripts/bump-version.sh`) increments `Config/BuildNumber` and writes `Config/Version.xcconfig`, from which Info.plist takes the build number and the marketing version in `VERSION`. Bump `VERSION` by hand for releases, and commit `Config/BuildNumber` with your changes.
- **Signing:** without a signing team the build is ad-hoc signed, and macOS may ask for Accessibility again after each rebuild. To keep the permission stable, copy `Config/Local.xcconfig.example` to `Config/Local.xcconfig` and set your team.
- **Tests:**

  ```bash
  cd Packages/OriaKit && swift test
  ```

  There are 85 tests covering cleanup rules, spoken commands, self-corrections, dictionary, spacing, the output guard, the shortcut state machine, dictation phases, app rules, settings persistence and migration, and the history database.

### Developer tools

```bash
Scripts/generate-test-audio.sh                   # synthetic test set in TestAudio/ (gitignored)
cd Packages/OriaKit
swift build -c release --product oria-bench
.build/release/oria-bench download parakeet-tdt-0.6b-v2
.build/release/oria-bench stt all ../../TestAudio  # WER, latency, RTFx, memory per model
.build/release/oria-bench cleanup-suite apple      # cleanup quality/latency: rules | apple
.build/release/oria-bench vad ../../TestAudio/02-fast.aiff   # VAD probabilities and auto-stop points
```

Oria Writer (MLX) needs the Metal library, so build the benchmark with xcodebuild for the `writer` provider:

```bash
xcodebuild -scheme oria-bench -configuration Release -derivedDataPath .build/xcode \
  -skipPackagePluginValidation -skipMacroValidation build
.build/xcode/Build/Products/Release/oria-bench cleanup-suite writer
```

Debug builds also include a debug panel (menu bar → Debug Panel…) with live pipeline state, per-stage latency, and "Dictate From Audio File…".

## Architecture

```
App/                     macOS app (AppKit + SwiftUI)
  Dictation/             DictationController: state machine, pipeline orchestration, latency
  Hotkeys/               Quartz event tap → shortcut events
  Insertion/             Accessibility / paste insertion, clipboard snapshot, keyboard layout
  Permissions/ Context/ History/ Vocabulary/ Models/ Settings/ Diagnostics/ UI/
Packages/OriaKit/
  OriaCore               Pure logic, no ML or AppKit: modes, prompts, cleanup rules,
                         self-corrections, spoken commands, dictionary, snippets, output guard,
                         formatting, settings, app rules, history (SQLite), catalogs
  OriaCohere             Cohere Transcribe on MLX (code vendored from soniqo/speech-swift, Apache-2.0)
  OriaEngines            Audio capture; Parakeet (FluidAudio), Whisper (WhisperKit), Cohere and cloud
                         (OpenAI, Gemini) speech providers; Apple Foundation Models provider; speech
                         model store, API keys (keychain) and model update checks
  OriaLLM                Oria Writer: MLX cleanup provider with a prefilled prompt cache
  oria-bench             Developer benchmark (STT and cleanup)
```

- **Provider protocols.** `SpeechRecognitionProvider` (`ParakeetProvider`, `WhisperProvider`, `CohereProvider`, `CloudSpeechRecognizer`) and `TextProcessingProvider` (`MLXCleanupProvider`, `AppleFoundationModelProvider`, `RuleBasedTextProcessor`) keep the engines swappable.
- **Design rationale and benchmarks:** docs/DECISIONS.md.

## Privacy

- By default, audio and text never leave your Mac. Network access is limited to model downloads and update checks (Hugging Face) and MaclovingKit's app update check.
- If you choose a cloud speech model, each recording is sent to that provider (OpenAI or Google) with your API key. AI cleanup still runs locally. Settings › Privacy says so while one is selected.
- No telemetry.
- Logs never contain dictated text.
- History lives in `~/Library/Application Support/Oria` and can be turned off or cleared from Settings.

## Known limitations

- **Undo:** text typed via Accessibility undoes cleanly in AppKit apps, and pasted text undoes as a normal paste. Some custom editors may group the undo differently.
- **Speech models:** Oria Balanced is English only; Oria Accurate adds 24 European languages; Whisper Multilingual covers 99 languages but is about 10× slower than Parakeet and has no live preview. Oria Global can't detect the language; it uses the one chosen in Settings (or the Mac's language) and has no live preview. Cloud models have no live preview. Spoken commands and self-correction rules are English-only; AI cleanup keeps the dictation's language.
- **Dictation length:** long dictations (over about 3 minutes) aren't tuned yet.
- **Oria Fast:** the planned small model (Parakeet 110M) is unavailable because it produces empty output on macOS 27.
- **fn shortcut:** macOS's own Globe-key action must be set to "Do Nothing" for fn to work reliably.
- **Model versions:** every model follows its publisher's latest version (an owner decision, 2026-11-10), so an upstream change reaches users without an Oria release. A new version must load (speech models) or match its SHA-256 (Oria Writer) before it replaces the old one, but its accuracy isn't re-tested.
- **Licensing:** see [THIRD_PARTY_NOTICES.md](../THIRD_PARTY_NOTICES.md). One upstream item still needs review before a commercial release.

## Roadmap

1. Hardware-based model recommendations once benchmarks from 8 and 16 GB Macs exist.
2. Update hosting: an appcast plus Developer ID credentials to turn on Sparkle.
3. iOS companion, custom prompts, snippets and voice macros (see the spec's future list).
