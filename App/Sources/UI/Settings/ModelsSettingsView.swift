import SwiftUI
import OriaCore
import OriaEngines

struct ModelsSettingsView: View {
    @Bindable var settings: SettingsStore
    let model: AppModel
    @State private var deletionError: String?
    @State private var pendingDeletion: PendingDeletion?
    /// Free disk space, read when the page appears (a volume query, not worth doing per render).
    @State private var availableStorage: Int64?
    /// A cloud model the user asked to use; confirmed before audio is ever sent.
    @State private var pendingCloudSelection: CloudSpeechProvider?

    enum PendingDeletion: Identifiable {
        case speech(SpeechModelID)
        case writer
        var id: String {
            switch self {
            case .speech(let id): id.rawValue
            case .writer: "writer"
            }
        }
    }

    init(model: AppModel) {
        self.model = model
        self.settings = model.settings
    }

    var body: some View {
        SettingsTab.models.page {
            OriaSection("About These Models") {
                CoreMLHighlight()
            }

            OriaSection("Speech Recognition", footer: "Downloaded from each model’s publisher, then used entirely on your Mac, even offline. Only the model in use is kept in memory.") {
                ForEach(visibleModels) { descriptor in
                    ModelCard(
                        name: descriptor.friendlyName,
                        summary: descriptor.summary,
                        detail: detail(for: descriptor),
                        symbol: symbol(for: descriptor),
                        state: model.models.state(of: descriptor.id),
                        isSelected: settings.settings.speechModel == descriptor.id,
                        isRecommended: descriptor.id == SpeechModelCatalog.defaultModel,
                        // Parakeet (FluidAudio) and Whisper (WhisperKit) run on Core ML; Cohere on MLX.
                        runsOnCoreML: descriptor.engine != .cohere,
                        updateProgress: model.models.updateProgress(of: .speech(descriptor.id)),
                        select: { settings.settings.speechModel = descriptor.id },
                        download: { model.models.download(descriptor.id) },
                        cancel: { model.models.cancelDownload(descriptor.id) },
                        delete: { pendingDeletion = .speech(descriptor.id) })
                }
            }

            OriaSection("Cloud Speech Recognition", footer: "Optional and off unless you choose one. With a cloud model, each recording is sent to that company and transcribed with your own API key, under their terms and pricing. Keys are kept in your keychain. If the service can’t be reached, Oria uses a downloaded local model instead.") {
                ForEach(SpeechModelCatalog.cloud) { descriptor in
                    if let provider = descriptor.engine.cloudProvider {
                        CloudModelCard(descriptor: descriptor, provider: provider, model: model) {
                            pendingCloudSelection = provider
                        }
                    }
                }
            }

            OriaSection("AI Cleanup", footer: "Optional. Loads while you speak and unloads after 15 minutes of inactivity.") {
                let writer = LanguageModelCatalog.descriptor(for: LanguageModelCatalog.defaultModel)
                ModelCard(
                    name: writer.friendlyName,
                    summary: writer.summary,
                    detail: writerDetail(writer),
                    symbol: "sparkles",
                    state: model.models.writerState,
                    isSelected: nil,
                    isRecommended: false,
                    runsOnCoreML: false,
                    updateProgress: model.models.updateProgress(of: .writer),
                    select: {},
                    download: { model.models.downloadWriter() },
                    cancel: { model.models.cancelWriterDownload() },
                    delete: { pendingDeletion = .writer })
            }

            if let deletionError {
                NoticeText(deletionError)
            }

            OriaSection("Updates", footer: "Model publishers improve their models from time to time. Oria checks once a day and installs a newer version in the background; the current one keeps working until the new one is ready.") {
                OriaToggleRow("Keep models up to date automatically", isOn: $settings.settings.autoUpdateModels)
                OriaRow("Latest versions", detail: updateStatus) {
                    Button(model.models.isCheckingForUpdates ? "Checking…" : "Check Now") {
                        Task { await model.models.checkForUpdates(force: true) }
                    }
                    .buttonStyle(OriaButtonStyle(compact: true))
                    .disabled(model.models.isCheckingForUpdates || !model.models.updates.isEmpty)
                }
            }

            OriaSection("This Mac") {
                OriaRow("Chip") { value(HardwareInfo.chipName) }
                OriaRow("Memory") { value(ByteCountFormatter.string(fromByteCount: HardwareInfo.physicalMemory, countStyle: .memory)) }
                OriaRow("Available storage") {
                    value(availableStorage.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "Unknown")
                }
                OriaRow("Models folder") {
                    Button("Show in Finder") {
                        _ = try? model.paths.ensureDirectory(model.paths.models)
                        NSWorkspace.shared.activateFileViewerSelecting([model.paths.models])
                    }
                    .buttonStyle(OriaButtonStyle(compact: true))
                }
            }
        }
        .onAppear {
            model.models.refresh()
            availableStorage = model.paths.availableCapacity()
        }
        .confirmationDialog(
            "Delete this model?", isPresented: Binding(get: { pendingDeletion != nil }, set: { if !$0 { pendingDeletion = nil } }),
            presenting: pendingDeletion
        ) { item in
            Button("Delete", role: .destructive) { delete(item) }
        } message: { item in
            Text("\(name(of: item)) will be removed from this Mac. You can download it again at any time.")
        }
        .confirmationDialog(
            "Send your dictations to \(pendingCloudSelection?.displayName ?? "")?",
            isPresented: Binding(get: { pendingCloudSelection != nil }, set: { if !$0 { pendingCloudSelection = nil } }),
            presenting: pendingCloudSelection
        ) { provider in
            Button("Use \(provider.displayName)") { settings.settings.speechModel = provider.modelID }
        } message: { provider in
            Text("Each recording will be uploaded to \(provider.displayName) and transcribed with your API key, under \(provider.displayName)’s terms and pricing. AI cleanup still runs on your Mac. You can switch back to a local model at any time.")
        }
    }

    private func value(_ text: String) -> some View {
        Text(text).font(.oria(12.5)).foregroundStyle(OriaTheme.secondaryText)
    }

    private var updateStatus: String {
        if let progress = model.models.updates.values.first {
            return "Installing an update… \(Int(progress * 100))%"
        }
        if model.models.isCheckingForUpdates { return "Checking…" }
        if let error = model.models.lastUpdateError { return "Last check failed: \(error)" }
        if let checked = model.models.lastUpdateCheck {
            return "Up to date · checked \(checked.formatted(.relative(presentation: .named)))"
        }
        return settings.settings.autoUpdateModels ? "Checked automatically" : "Automatic updates are off"
    }

    private var visibleModels: [SpeechModelDescriptor] {
        SpeechModelCatalog.local.filter { $0.isFeatured || settings.settings.showTechnicalModelNames || $0.id == settings.settings.speechModel }
    }

    private func name(of item: PendingDeletion) -> String {
        switch item {
        case .speech(let id): SpeechModelCatalog.descriptor(for: id).friendlyName
        case .writer: LanguageModelCatalog.descriptor(for: LanguageModelCatalog.defaultModel).friendlyName
        }
    }

    private func delete(_ item: PendingDeletion) {
        Task {
            do {
                switch item {
                case .speech(let id):
                    if id == settings.settings.speechModel { await model.speech.unloadAll() }
                    try await model.models.delete(id)
                case .writer:
                    await model.dictation.releaseModels()
                    try model.models.deleteWriter()
                    model.dictation.warmUp()
                }
                deletionError = nil
            } catch {
                deletionError = error.localizedDescription
            }
        }
    }

    private func symbol(for descriptor: SpeechModelDescriptor) -> String {
        switch descriptor.languages {
        case .englishOnly: "waveform"
        case .european25: "waveform.badge.plus"
        case .multilingual: "globe"
        case .cohere14: "globe.asia.australia"
        case .cloud: "icloud"
        }
    }

    private func detail(for descriptor: SpeechModelDescriptor) -> String {
        var parts = [descriptor.languages.label]
        if settings.settings.showTechnicalModelNames { parts.insert(descriptor.technicalName, at: 0) }
        parts.append(sizeText(state: model.models.state(of: descriptor.id), download: descriptor.approximateDownloadBytes))
        return parts.joined(separator: " · ")
    }

    private func writerDetail(_ writer: LanguageModelDescriptor) -> String {
        var parts: [String] = []
        if settings.settings.showTechnicalModelNames { parts.append("\(writer.technicalName) · \(writer.license)") }
        parts.append(sizeText(state: model.models.writerState, download: writer.approximateDownloadBytes))
        parts.append("~\(ByteCountFormatter.string(fromByteCount: writer.approximateMemoryBytes, countStyle: .memory)) while active")
        return parts.joined(separator: " · ")
    }

    private func sizeText(state: ModelLibrary.State, download: Int64) -> String {
        if case .downloaded(let size) = state { return ByteCountFormatter.string(fromByteCount: size, countStyle: .file) + " on disk" }
        return ByteCountFormatter.string(fromByteCount: download, countStyle: .file) + " download"
    }
}

/// Explains why Oria's speech models use Core ML, naming this Mac's chip.
private struct CoreMLHighlight: View {
    private var chip: String { HardwareInfo.chipName }
    private var isAppleSilicon: Bool { chip.hasPrefix("Apple") }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            IconTile(symbol: "cpu", size: 34, filled: true)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text("Core ML").font(.oria(13, .semibold))
                    Badge(text: "Optimized for this Mac", symbol: "bolt.fill")
                }
                Text(detail)
                    .font(.oria(12))
                    .foregroundStyle(OriaTheme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .accessibilityElement(children: .combine)
    }

    private var detail: String {
        let hardware = isAppleSilicon ? "the Neural Engine in your \(chip)" : "this Mac’s hardware"
        return "Oria’s Parakeet and Whisper models run on Core ML, Apple’s engine for on-device AI. Core ML uses \(hardware), so dictation is faster and uses far less power than generic versions of these models. Oria Global runs on the GPU with Apple’s MLX."
    }
}

/// One installable model: icon, name and badges, details, and a single clear action.
private struct ModelCard: View {
    let name: String
    let summary: String
    let detail: String
    let symbol: String
    let state: ModelLibrary.State
    /// nil for models that aren't chosen from a list (Oria Writer).
    let isSelected: Bool?
    let isRecommended: Bool
    let runsOnCoreML: Bool
    /// Progress of a background update to a newer version, if one is installing.
    let updateProgress: Double?
    let select: () -> Void
    let download: () -> Void
    let cancel: () -> Void
    let delete: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            IconTile(symbol: symbol, size: 34, filled: isSelected == true)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(name).font(.oria(13, .semibold))
                    if isSelected == true { Badge(text: "In use", symbol: "checkmark", filled: true) }
                    if runsOnCoreML { Badge(text: "Core ML", symbol: "cpu") }
                    if isRecommended, isSelected != true { Badge(text: "Recommended") }
                }
                Text(summary).font(.oria(12)).foregroundStyle(OriaTheme.secondaryText)
                if case .downloading(let progress) = state {
                    HStack(spacing: 8) {
                        OriaProgressBar(value: progress).frame(maxWidth: 220)
                        Text("\(Int(progress * 100))%").font(.oria(11).monospacedDigit()).foregroundStyle(OriaTheme.secondaryText)
                    }
                    .padding(.top, 3)
                } else if case .failed(let message) = state {
                    NoticeText(message).lineLimit(2)
                } else if let updateProgress {
                    HStack(spacing: 8) {
                        Text("Updating to the latest version").font(.oria(11)).foregroundStyle(OriaTheme.secondaryText)
                        OriaProgressBar(value: updateProgress).frame(maxWidth: 140)
                        Text("\(Int(updateProgress * 100))%").font(.oria(11).monospacedDigit()).foregroundStyle(OriaTheme.secondaryText)
                    }
                    .padding(.top, 3)
                } else {
                    Text(detail).font(.oria(11)).foregroundStyle(OriaTheme.tertiaryText)
                }
            }
            Spacer(minLength: 8)
            actions
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
        .oriaRowSeparator()
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var actions: some View {
        switch state {
        case .notDownloaded:
            Button("Download", action: download).buttonStyle(OriaButtonStyle(kind: .primary, compact: true))
        case .failed:
            Button("Retry", action: download).buttonStyle(OriaButtonStyle(kind: .primary, compact: true))
        case .downloading:
            Button("Cancel", action: cancel).buttonStyle(OriaButtonStyle(compact: true))
        case .downloaded:
            HStack(spacing: 6) {
                if isSelected == false {
                    Button("Use", action: select).buttonStyle(OriaButtonStyle(compact: true))
                }
                Button(action: delete) {
                    Image(systemName: "trash")
                }
                .buttonStyle(OriaIconButtonStyle(size: 26))
                .help("Delete \(name) from this Mac")
                .accessibilityLabel("Delete \(name)")
            }
        }
    }
}

/// A cloud speech model: add or change the API key, and choose it.
private struct CloudModelCard: View {
    let descriptor: SpeechModelDescriptor
    let provider: CloudSpeechProvider
    let model: AppModel
    let requestSelection: () -> Void
    @State private var isEditing = false
    @State private var keyDraft = ""
    @State private var error: String?

    private var settings: SettingsStore { model.settings }
    private var hasKey: Bool { model.models.state(of: descriptor.id).isDownloaded }
    private var isSelected: Bool { settings.settings.speechModel == descriptor.id }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                IconTile(symbol: "icloud", size: 34, filled: isSelected)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(descriptor.friendlyName).font(.oria(13, .semibold))
                        if isSelected { Badge(text: "In use", symbol: "checkmark", filled: true) }
                        Badge(text: "Cloud", symbol: "icloud")
                    }
                    Text(descriptor.summary).font(.oria(12)).foregroundStyle(OriaTheme.secondaryText)
                    if let message = error ?? model.models.cloudErrors[provider] {
                        NoticeText(message).lineLimit(2)
                    } else {
                        Text(detail).font(.oria(11)).foregroundStyle(OriaTheme.tertiaryText)
                    }
                }
                Spacer(minLength: 8)
                if !isEditing { actions }
            }
            if isEditing {
                HStack(spacing: 8) {
                    SecureField("Paste your \(provider.displayName) API key", text: $keyDraft)
                        .textFieldStyle(OriaFieldStyle())
                        .onSubmit(save)
                        .accessibilityLabel("\(descriptor.friendlyName) API key")
                    Button("Save", action: save)
                        .buttonStyle(OriaButtonStyle(kind: .primary, compact: true))
                        .disabled(keyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .keyboardShortcut(.defaultAction)
                    Button("Cancel") { isEditing = false; keyDraft = "" }
                        .buttonStyle(OriaButtonStyle(compact: true))
                        .keyboardShortcut(.cancelAction)
                }
                .padding(.leading, 46)
                Link("Get an API key from \(provider.displayName)", destination: provider.keyPageURL)
                    .font(.oria(11.5))
                    .padding(.leading, 46)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
        .oriaRowSeparator()
        .accessibilityElement(children: .contain)
    }

    private var detail: String {
        var parts = [descriptor.languages.label]
        if settings.settings.showTechnicalModelNames { parts.insert(descriptor.technicalName, at: 0) }
        parts.append(hasKey ? "API key saved in your keychain" : "Needs your API key")
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private var actions: some View {
        if hasKey {
            HStack(spacing: 6) {
                if !isSelected {
                    Button("Use", action: requestSelection).buttonStyle(OriaButtonStyle(compact: true))
                }
                Button("Change Key") { isEditing = true }.buttonStyle(OriaButtonStyle(compact: true))
                Button(action: removeKey) { Image(systemName: "trash") }
                    .buttonStyle(OriaIconButtonStyle(size: 26))
                    .help("Remove your \(provider.displayName) API key")
                    .accessibilityLabel("Remove \(descriptor.friendlyName) API key")
            }
        } else {
            Button("Add API Key") { isEditing = true }
                .buttonStyle(OriaButtonStyle(kind: .primary, compact: true))
        }
    }

    private func save() {
        do {
            try model.models.setAPIKey(keyDraft, for: provider)
            keyDraft = ""
            isEditing = false
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func removeKey() {
        do {
            try model.models.removeAPIKey(for: provider)
            error = nil
            if isSelected {
                // Back to a local model, so dictation keeps working.
                let local = SpeechModelCatalog.local.first { model.models.state(of: $0.id).isDownloaded }
                settings.settings.speechModel = local?.id ?? SpeechModelCatalog.defaultModel
            }
        } catch {
            self.error = error.localizedDescription
        }
    }
}
