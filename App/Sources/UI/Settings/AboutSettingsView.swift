import SwiftUI

struct AboutSettingsView: View {
    let model: AppModel

    /// Version only: the build number is never shown on screen.
    private var version: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        return "Version \(short)"
    }

    var body: some View {
        VStack(spacing: 18) {
            Spacer(minLength: 10)
            ZStack {
                BrandOrb(size: 132)
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 64, height: 64)
                    .opacity(0)  // keeps the app icon accessible to VoiceOver without showing it twice
            }
            VStack(spacing: 5) {
                Text("Oria")
                    .font(.oria(30, .semibold))
                Text("Speak naturally. Write clearly.")
                    .font(.oria(15))
                    .foregroundStyle(OriaTheme.secondaryText)
                Text(version)
                    .font(.oria(11))
                    .foregroundStyle(OriaTheme.tertiaryText)
            }
            Text("Private AI dictation for Mac. Speech recognition and text cleanup run on your Mac, and your voice never leaves it unless you choose a cloud speech model.")
                .font(.oria(13))
                .multilineTextAlignment(.center)
                .foregroundStyle(OriaTheme.secondaryText)
                .frame(maxWidth: 400)
            HStack(spacing: 10) {
                if let notices = Bundle.main.url(forResource: "Acknowledgements", withExtension: "txt") {
                    Button("Acknowledgements") { NSWorkspace.shared.open(notices) }
                        .buttonStyle(.oriaSecondary)
                }
                Button("Show Data Folder") {
                    _ = try? model.paths.ensureDirectory(model.paths.root)
                    NSWorkspace.shared.activateFileViewerSelecting([model.paths.root])
                }
                .buttonStyle(.oriaSecondary)
            }
            Spacer()
            Text("Speech: NVIDIA Parakeet (CC BY 4.0) via FluidAudio · Whisper via WhisperKit · AI: Qwen3 (Apache 2.0) via MLX")
                .font(.oria(10.5))
                .foregroundStyle(OriaTheme.tertiaryText)
                .multilineTextAlignment(.center)
                .padding(.bottom, 18)
        }
        .padding(.horizontal, 30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
