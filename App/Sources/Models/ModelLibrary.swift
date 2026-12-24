import Foundation
import Observation
import OriaCore
import OriaEngines
import OriaLLM

/// UI-facing state of every model: downloaded, downloading, updating, or not installed; the
/// cloud models' API keys; and automatic updates to the publishers' latest versions.
@MainActor
@Observable
final class ModelLibrary {
    enum State: Equatable {
        case notDownloaded
        case downloading(progress: Double)
        case downloaded(sizeOnDisk: Int64)
        case failed(String)

        var isDownloaded: Bool {
            if case .downloaded = self { return true }
            return false
        }

        var isDownloading: Bool {
            if case .downloading = self { return true }
            return false
        }
    }

    private(set) var states: [SpeechModelID: State] = [:]
    /// State of the local AI cleanup model (Oria Writer).
    private(set) var writerState: State = .notDownloaded

    /// Models being updated to a newer version, with download progress (0…1).
    private(set) var updates: [UpdateTarget: Double] = [:]
    private(set) var isCheckingForUpdates = false
    private(set) var lastUpdateCheck: Date?
    private(set) var lastUpdateError: String?
    /// The last error from each cloud provider; nil once a request succeeds.
    private(set) var cloudErrors: [CloudSpeechProvider: String] = [:]

    @ObservationIgnored let store: SpeechModelStore
    @ObservationIgnored let languageStore: LanguageModelStore
    @ObservationIgnored private let paths: OriaPaths
    @ObservationIgnored private let versions = ModelVersionChecker()
    @ObservationIgnored private var manifest: ModelManifest
    /// Whether a model can be swapped now (no dictation in progress).
    @ObservationIgnored var isIdle: () -> Bool = { true }
    /// Unloads a model before its files are replaced.
    @ObservationIgnored var willReplace: ((UpdateTarget) async -> Void)?
    /// Called once an updated model is installed.
    @ObservationIgnored var didUpdate: ((UpdateTarget) -> Void)?
    @ObservationIgnored private var tasks: [SpeechModelID: Task<Void, Never>] = [:]
    @ObservationIgnored private var writerTask: Task<Void, Never>?
    /// Called after a speech model finishes downloading.
    @ObservationIgnored var onDownloaded: ((SpeechModelID) -> Void)?
    /// Called after the cleanup model finishes downloading or is deleted.
    @ObservationIgnored var onWriterChanged: (() -> Void)?
    @ObservationIgnored private let logger = OriaLog.logger(.model)

    init(store: SpeechModelStore, languageStore: LanguageModelStore, paths: OriaPaths) {
        self.store = store
        self.languageStore = languageStore
        self.paths = paths
        self.manifest = ModelManifest.load(from: paths.modelManifest)
        // An update cut off by quitting leaves up to several gigabytes behind. No update runs yet.
        try? FileManager.default.removeItem(at: paths.modelStaging)
        refresh()
    }

    var isWriterDownloaded: Bool { writerState.isDownloaded }

    func state(of id: SpeechModelID) -> State {
        states[id] ?? .notDownloaded
    }

    var isAnyDownloading: Bool { states.values.contains { $0.isDownloading } || writerState.isDownloading }

    /// Re-reads what's installed. Assigns only what changed, so views and the menu bar icon
    /// (which observe these states) aren't invalidated on every popover open.
    func refresh() {
        if !writerState.isDownloading {
            let id = LanguageModelCatalog.defaultModel
            let writer: State = languageStore.isDownloaded(id) ? .downloaded(sizeOnDisk: languageStore.sizeOnDisk(id)) : .notDownloaded
            if writer != writerState { writerState = writer }
        }
        for descriptor in SpeechModelCatalog.all where !(states[descriptor.id]?.isDownloading ?? false) {
            let state: State
            switch store.installState(of: descriptor.id) {
            case .notDownloaded: state = .notDownloaded
            case .downloaded(let size): state = .downloaded(sizeOnDisk: size)
            }
            if states[descriptor.id] != state { states[descriptor.id] = state }
        }
    }

    /// Download progress is published in 0.5% steps: callbacks arrive far more often, and each
    /// publish redraws the Models page and the menu bar icon.
    private static func progressStep(_ fraction: Double) -> Int { Int(fraction * 200) }

    func download(_ id: SpeechModelID) {
        guard tasks[id] == nil else { return }
        states[id] = .downloading(progress: 0)
        let store = self.store
        let report: @Sendable (Double) -> Void = { [weak self] fraction in
            Task { @MainActor in self?.updateProgress(fraction, for: id) }
        }
        tasks[id] = Task { [weak self] in
            do {
                try await store.download(id, progress: report)
                // Cancelled: `cancelDownload` has set the state, which may belong to a new download by now.
                guard let self, !Task.isCancelled else { return }
                self.tasks[id] = nil
                self.states[id] = nil
                self.refresh()
                self.onDownloaded?(id)
                await self.recordInstalledVersion(.speech(id))
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.tasks[id] = nil
                self.states[id] = .failed(error.localizedDescription)
            }
        }
    }

    private func updateProgress(_ fraction: Double, for id: SpeechModelID) {
        guard case .downloading(let current) = state(of: id),
            Self.progressStep(fraction) != Self.progressStep(current)
        else { return }
        states[id] = .downloading(progress: fraction)
    }

    func cancelDownload(_ id: SpeechModelID) {
        tasks[id]?.cancel()
        tasks[id] = nil
        states[id] = .notDownloaded
        Task { try? await store.delete(id) }
    }

    // MARK: - Oria Writer

    func downloadWriter() {
        guard writerTask == nil else { return }
        writerState = .downloading(progress: 0)
        let store = languageStore
        let report: @Sendable (Double) -> Void = { [weak self] fraction in
            Task { @MainActor in
                guard let self, case .downloading(let current) = self.writerState,
                    Self.progressStep(fraction) != Self.progressStep(current)
                else { return }
                self.writerState = .downloading(progress: fraction)
            }
        }
        writerTask = Task { [weak self] in
            do {
                try await store.download(LanguageModelCatalog.defaultModel, progress: report)
                guard let self, !Task.isCancelled else { return }
                self.writerTask = nil
                self.writerState = .notDownloaded
                self.refresh()
                self.onWriterChanged?()
                await self.recordInstalledVersion(.writer)
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.writerTask = nil
                self.writerState = .failed(error.localizedDescription)
            }
        }
    }

    func cancelWriterDownload() {
        writerTask?.cancel()
        writerTask = nil
        writerState = .notDownloaded
    }

    func deleteWriter() throws {
        try languageStore.delete(LanguageModelCatalog.defaultModel)
        forgetVersion(.writer)
        refresh()
        onWriterChanged?()
    }

    func delete(_ id: SpeechModelID) async throws {
        try await store.delete(id)
        forgetVersion(.speech(id))
        refresh()
    }

    // MARK: - Cloud models

    func hasAPIKey(_ provider: CloudSpeechProvider) -> Bool { store.keys.hasKey(for: provider) }

    func setAPIKey(_ key: String, for provider: CloudSpeechProvider) throws {
        try store.keys.setKey(key, for: provider)
        cloudErrors[provider] = nil
        refresh()
    }

    func removeAPIKey(for provider: CloudSpeechProvider) throws {
        try store.keys.removeKey(for: provider)
        cloudErrors[provider] = nil
        refresh()
    }

    func recordCloudResult(_ error: String?, for provider: CloudSpeechProvider) {
        if cloudErrors[provider] != error { cloudErrors[provider] = error }
    }

    // MARK: - Updates

    enum UpdateTarget: Hashable, Sendable {
        case speech(SpeechModelID)
        case writer

        var key: String {
            switch self {
            case .speech(let id): id.rawValue
            case .writer: LanguageModelCatalog.defaultModel.rawValue
            }
        }
    }

    func updateProgress(of target: UpdateTarget) -> Double? { updates[target] }

    /// Checks every downloaded model against its publisher's latest version and installs newer
    /// ones in the background. Each model is checked at most once a day unless `force` is set.
    func checkForUpdates(force: Bool = false) async {
        guard !isCheckingForUpdates else { return }
        isCheckingForUpdates = true
        defer { isCheckingForUpdates = false }
        var failure: String?
        var targets: [UpdateTarget] = SpeechModelCatalog.local
            .filter { state(of: $0.id).isDownloaded }
            .map { .speech($0.id) }
        if writerState.isDownloaded { targets.append(.writer) }
        for target in targets {
            do {
                try await checkForUpdate(target, force: force)
            } catch {
                failure = error.localizedDescription
                logger.error("Update check for \(target.key, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
            }
        }
        lastUpdateCheck = Date()
        lastUpdateError = failure
    }

    private func checkForUpdate(_ target: UpdateTarget, force: Bool) async throws {
        guard let source = source(of: target), updates[target] == nil else { return }
        let existing = manifest.entries[target.key]
        guard force || ModelUpdateSchedule.isDue(lastChecked: existing?.lastChecked) else { return }
        let published = try await versions.latest(source)
        let installedAt = existing?.installedAt ?? installDate(of: target) ?? Date()
        let isNewer: Bool
        if let existing {
            isNewer = existing.fingerprint != published.fingerprint
        } else {
            // Installed before Oria tracked versions: newer if published after the download.
            isNewer = published.lastModified.map { $0 > installedAt.addingTimeInterval(60) } ?? false
        }
        guard isNewer else {
            saveVersion(target, ModelManifest.Entry(
                fingerprint: published.fingerprint, revision: published.revision, installedAt: installedAt, lastChecked: Date()))
            return
        }
        logger.info("Updating \(target.key, privacy: .public) to \(published.revision, privacy: .public)")
        try await install(target, revision: published.revision)
        saveVersion(target, ModelManifest.Entry(
            fingerprint: published.fingerprint, revision: published.revision, installedAt: Date(), lastChecked: Date()))
        refresh()
        didUpdate?(target)
    }

    private func install(_ target: UpdateTarget, revision: String) async throws {
        updates[target] = 0
        defer { updates[target] = nil }
        let report: @Sendable (Double) -> Void = { [weak self] fraction in
            Task { @MainActor in
                guard let self, let current = self.updates[target],
                    Self.progressStep(fraction) != Self.progressStep(current)
                else { return }
                self.updates[target] = fraction
            }
        }
        switch target {
        case .speech(let id):
            let staged = try await store.stageUpdate(id, revision: revision, progress: report)
            await waitUntilIdle()
            await willReplace?(target)
            do {
                try await store.commit(staged)
            } catch {
                await store.discard(staged)
                throw error
            }
        case .writer:
            let staging = paths.modelStaging.appendingPathComponent("writer", isDirectory: true)
            let id = LanguageModelCatalog.defaultModel
            try await languageStore.stageUpdate(id, revision: revision, staging: staging, progress: report)
            await waitUntilIdle()
            await willReplace?(target)
            try languageStore.commitUpdate(id, staging: staging)
        }
    }

    private func waitUntilIdle() async {
        while !isIdle() {
            try? await Task.sleep(for: .seconds(2))
        }
    }

    private func source(of target: UpdateTarget) -> PublishedModelSource? {
        switch target {
        case .speech(let id): store.source(of: id)
        case .writer: PublishedModelSource(repository: LanguageModelCatalog.descriptor(for: LanguageModelCatalog.defaultModel).repository)
        }
    }

    private func installDate(of target: UpdateTarget) -> Date? {
        let folder: URL? = switch target {
        case .speech(let id): store.installedFolder(of: id)
        case .writer: languageStore.installedFolder(LanguageModelCatalog.defaultModel)
        }
        guard let folder else { return nil }
        return (try? folder.resourceValues(forKeys: [.creationDateKey]))?.creationDate
    }

    /// After a fresh download: the files are the publisher's latest, so remember that version.
    private func recordInstalledVersion(_ target: UpdateTarget) async {
        guard let source = source(of: target), let published = try? await versions.latest(source) else { return }
        saveVersion(target, ModelManifest.Entry(
            fingerprint: published.fingerprint, revision: published.revision, installedAt: Date(), lastChecked: Date()))
    }

    private func saveVersion(_ target: UpdateTarget, _ entry: ModelManifest.Entry) {
        manifest.entries[target.key] = entry
        persistManifest()
    }

    private func forgetVersion(_ target: UpdateTarget) {
        guard manifest.entries.removeValue(forKey: target.key) != nil else { return }
        persistManifest()
    }

    private func persistManifest() {
        do {
            try manifest.save(to: paths.modelManifest)
        } catch {
            logger.error("Couldn't save installed.json: \(error.localizedDescription, privacy: .public)")
        }
    }
}
