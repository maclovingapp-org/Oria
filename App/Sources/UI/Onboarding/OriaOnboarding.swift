import AVFoundation
import MaclovingOnboarding
import Observation
import OriaCore
import SwiftUI

/// Oria's first-run onboarding, built on the shared Macloving template: what Oria does, the two
/// permissions, the speech model download, and how to start.
@MainActor
enum OriaOnboarding {
    /// Shows onboarding now (first launch, the setup banner, or Help › Welcome to Oria).
    static func show(model: AppModel) {
        model.permissions.beginWatching()
        let choices = OnboardingChoices()
        MaclovingOnboarding.show(pages: { pages(model: model, choices: choices) }) { outcome in
            // Finished or skipped: either way it has been seen, and it stays in the Help menu.
            model.settings.settings.hasCompletedOnboarding = true
            model.permissions.endWatching()
            if outcome == .completed { choices.apply() }
        }
    }

    @OnboardingBuilder
    static func pages(model: AppModel, choices: OnboardingChoices = OnboardingChoices()) -> [OnboardingPage] {
        OnboardingPage.welcome(
            title: "Welcome to Oria",
            message: "Hold a key, speak, and your words appear wherever you’re typing, cleaned up and punctuated.",
            items: [
                OnboardingItem(symbol: "text.cursor", title: "Works in any app", detail: "Mail, Slack, Xcode, your browser."),
                OnboardingItem(symbol: "sparkles", title: "Cleans up as you go", detail: "Removes “um” and false starts, and fixes punctuation."),
                OnboardingItem(symbol: "lock", title: "Runs on your Mac", detail: "No account and no analytics. Cloud speech models are optional and off."),
            ])
        OnboardingPage.permission(microphone)
        OnboardingPage.permission(.accessibility(
            reason: "Oria needs Accessibility to type your words into other apps and to notice your shortcut."))
        OnboardingPage.custom(
            id: "model", title: "Download the speech model",
            message: "A one-time download from its publisher. After that, dictation works offline.",
            symbol: OnboardingSymbol("arrow.down.circle")
        ) {
            ModelDownloadRows(model: model)
        }
        OnboardingPage.done(
            title: "You’re ready",
            message: "\(model.shortcutDescription) anywhere to dictate.",
            items: [
                OnboardingItem(symbol: "gearshape", title: "Settings", detail: "Change the shortcut, modes and models."),
                OnboardingItem(symbol: "questionmark.circle", title: "Help menu", detail: "Open this guide again from Welcome to Oria."),
            ],
            finishTitle: "Start Dictating"
        ) {
            Toggle("Open Oria at login", isOn: Binding(get: { choices.openAtLogin }, set: { choices.openAtLogin = $0 }))
                .toggleStyle(.switch)
                .frame(maxWidth: 440, alignment: .leading)
        }
    }

    private static var microphone: OnboardingPermission {
        OnboardingPermission(
            id: "microphone", name: "Microphone", symbol: OnboardingSymbol("mic.fill", tint: .orange),
            reason: "Oria listens only while you hold the shortcut, and transcribes on your Mac.",
            settingsURL: URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!,
            isGranted: { AVCaptureDevice.authorizationStatus(for: .audio) == .authorized },
            request: {
                // The first time, macOS asks in its own alert and adds Oria to the list.
                if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
                    AVCaptureDevice.requestAccess(for: .audio) { _ in }
                }
            })
    }
}

/// The speech model (needed) and Oria Writer (optional), with live download progress.
private struct ModelDownloadRows: View {
    let model: AppModel

    private var speechID: SpeechModelID { model.settings.settings.speechModel }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            let speech = SpeechModelCatalog.descriptor(for: speechID)
            row(
                title: speech.friendlyName, detail: "\(speech.languages.label) · \(size(speech.approximateDownloadBytes))",
                state: model.models.state(of: speechID)
            ) { model.models.download(speechID) }
            Divider()
            let writer = LanguageModelCatalog.descriptor(for: LanguageModelCatalog.defaultModel)
            row(
                title: "\(writer.friendlyName) (optional)", detail: "Smarter AI cleanup · \(size(writer.approximateDownloadBytes))",
                state: model.models.writerState
            ) { model.models.downloadWriter() }
            Text("You can finish setting up while the downloads run.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.top, 4)
        }
        .frame(maxWidth: 440)
    }

    private func size(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    @ViewBuilder
    private func row(title: String, detail: String, state: ModelLibrary.State, download: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(detail).font(.callout).foregroundStyle(.secondary)
                if case .failed(let message) = state {
                    Text(message).font(.callout).foregroundStyle(.red).lineLimit(2)
                }
            }
            Spacer(minLength: 12)
            switch state {
            case .notDownloaded:
                Button("Download", action: download)
            case .failed:
                Button("Try Again", action: download)
            case .downloading(let progress):
                ProgressView(value: progress)
                    .frame(width: 110)
                    .accessibilityLabel("\(title) download")
                    .accessibilityValue("\(Int(progress * 100)) percent")
            case .downloaded:
                Label("Ready", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .labelStyle(.titleAndIcon)
            }
        }
        .accessibilityElement(children: .contain)
    }
}

/// What the person chose during onboarding, applied when they finish it.
@MainActor
@Observable
final class OnboardingChoices {
    /// On by default, as before: a dictation app should be there after a restart.
    var openAtLogin = true

    func apply() {
        let launchAtLogin = LaunchAtLogin()
        launchAtLogin.refresh()
        if openAtLogin != launchAtLogin.isEnabled { launchAtLogin.set(openAtLogin) }
    }
}
