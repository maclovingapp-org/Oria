<p align="center">
  <a href="https://macloving.app/apps/oria"><img src="docs/icon.png" width="128" height="128" alt="Oria app icon"></a>
</p>

<h1 align="center">Oria for Mac</h1>

<p align="center"><strong>Speak naturally, write clearly: private AI dictation for your Mac.</strong></p>

<p align="center">
  <img alt="macOS: 14+" src="https://img.shields.io/badge/macOS-14%2B-1f6feb">
  <img alt="Mac: Apple silicon" src="https://img.shields.io/badge/Mac-Apple%20silicon-444">
  <img alt="License: GPL-3.0" src="https://img.shields.io/badge/License-GPL--3.0-2ea043">
  <img alt="Price: Free" src="https://img.shields.io/badge/Price-Free-8957e5">
</p>

<p align="center">
  <a href="https://macloving.app/download/oria"><strong>Download</strong></a> ·
  <a href="https://macloving.app/apps/oria">Website</a> ·
  <a href="#features">Features</a> ·
  <a href="#questions">Questions</a> ·
  <a href="https://macloving.app/support">Support</a>
</p>

Get through email, messages and notes by talking, and end up with text you'd be happy to send.

<!-- screenshot: docs/screenshot-light.png and docs/screenshot-dark.png go here once they exist -->

## What it does

Oria is a dictation app that lives in your menu bar. Hold a key, speak, let go, and your words appear at the cursor in whichever app you're using, tidied up as if you'd typed them with care.

It's for anyone who thinks faster than they type, from people who answer a lot of email to developers who want SpeechRecognitionManager spelled the way the code spells it.

Use it to:

- Answer email and messages out loud instead of at the keyboard
- Turn a rambling thought into something readable
- Rework a paragraph you've already written without retyping it

## Features

- **Hold to talk:** Use push-to-talk or toggle on a shortcut you choose, with an optional auto-stop.
- **Languages:** The default model handles English; optional models add 25 European languages or 99 with Whisper.
- **AI cleanup:** Removes fillers, resolves "Thursday, actually Friday" and adds punctuation.
- **Modes per app:** Professional in Mail, Message in Slack, Developer in Xcode and Terminal, plus your own rules.
- **Voice editing:** Select text and say "make this shorter" or "turn this into bullet points".
- **Dictionary:** Teach it names and spellings, and let it offer to learn from your corrections.
- **Voice snippets:** Say "my calendar link" and your saved text goes in exactly as you wrote it.
- **Searchable history:** Find, copy or re-insert past dictations, or turn history off.

## Install

1. [Download Oria](https://macloving.app/download/oria) from macloving.app.
2. Open the disk image and drag Oria to Applications.
3. Open it. Oria checks macloving.app for updates and installs them when you agree.

The download is signed and notarized by Apple. It's free, with no Macloving account.

## Requirements

- macOS 14 or later
- A Mac with Apple silicon
- An internet connection for the first model download. Oria Writer uses about 3.2 GB of memory while loaded.

### Permissions

| Permission | Why |
| --- | --- |
| Microphone | To hear you while you dictate. |
| Accessibility | To notice your shortcut from any app and put text at the cursor. |

## Privacy

- **Network:** Downloads the speech and writing models you choose from Hugging Face, and checks macloving.app for updates. If you choose a cloud model, it also connects to OpenAI or Google.
- **Your data:** History, dictionary, snippets and settings are stored on your Mac. Recordings aren't kept unless you choose to keep them. No account or analytics.
- **AI:** Speech recognition and cleanup run on your Mac, using Parakeet or Whisper for speech and Oria Writer or Apple Intelligence for text. Nothing is sent to an AI service unless you choose a cloud model (OpenAI or Google Gemini) with your own API key. Oria asks first, and then each recording goes to that company.

Read the full [privacy policy](https://macloving.app/privacy).

## Questions

### Does it work without an internet connection?

Yes, once your models are on your Mac.

### Will it type into password fields?

No. Oria refuses password fields and stays out of password managers such as 1Password and Bitwarden.

### What happens to my clipboard?

Native text fields get your words directly, with undo. Elsewhere Oria pastes, then puts your clipboard back.

### Do I have to download the large writing model?

No. Without it, Oria uses Apple Intelligence where your Mac has it, and otherwise a simpler rule-based cleanup.

## Build from source

You need Xcode 27 or later.

```bash
git clone https://github.com/maclovingapp-org/Oria.git
cd Oria
open Oria.xcodeproj
```

Pick the **Oria** scheme, choose your own team under Signing & Capabilities, and press Run.

[docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) explains how the code is laid out and tested.

## Help and contributing

- Found a bug or have an idea? [Open an issue](https://github.com/maclovingapp-org/Oria/issues).
- Want to send a change? Read [CONTRIBUTING.md](CONTRIBUTING.md) first.
- Found a security problem? Please report it privately. [SECURITY.md](SECURITY.md) explains how.

## More free Mac apps from Macloving

- [Capture Duo](https://macloving.app/apps/captureduo): Record your screen and yourself, then edit or share it.
- [ChatBase](https://macloving.app/apps/chatbase): Messenger and Instagram messages in one Mac window.
- [ClipboardPop](https://github.com/maclovingapp-org/ClipboardPop): A fast, private clipboard history in your menu bar.
- [Laterly](https://github.com/maclovingapp-org/Laterly): Save links to read later, and keep a clean copy of every article on your Mac.

See [all apps](https://macloving.app/apps).

## License

Oria is released under the [GPL-3.0 license](LICENSE). Third-party parts keep their own licenses.

The Macloving and Oria names, logos and icons are not covered by that license. Please use your own if you publish a changed version.

© 2026 Macloving, a Space Cherries LLC product.
