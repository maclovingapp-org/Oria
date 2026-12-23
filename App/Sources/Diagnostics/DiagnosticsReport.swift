import AppKit
import OriaCore
import OriaEngines

/// A plain-text diagnostics summary. Never includes dictated text.
@MainActor
enum DiagnosticsReport {
    /// The report as shown in Settings: the same text with the build number left out of the first line.
    /// "Copy Diagnostics" copies the full report, build number included.
    static func onScreen(_ report: String) -> String {
        guard !report.isEmpty else { return report }
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let rest = report.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false).dropFirst()
        return (["Oria \(version)"] + rest.map(String.init)).joined(separator: "\n")
    }

    static func make(model: AppModel) async -> String {
        let settings = model.settings.settings
        let descriptor = SpeechModelCatalog.descriptor(for: settings.speechModel)
        let loaded = await model.speech.loadedModel
        let bundle = Bundle.main
        let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"

        var lines: [String] = []
        lines.append("Oria \(version) (\(build))")
        lines.append("macOS: \(HardwareInfo.osVersion)")
        lines.append("Mac: \(HardwareInfo.modelIdentifier) · \(HardwareInfo.chipName) · \(HardwareInfo.architecture)")
        lines.append("Memory: \(format(HardwareInfo.physicalMemory)) total, \(format(availableMemory())) available, Oria using \(format(MemoryFootprint.current()))")
        lines.append("Disk: \(model.paths.availableCapacity().map(formatDisk) ?? "unknown") free")
        lines.append("")
        lines.append("Speech model: \(descriptor.friendlyName) [\(descriptor.id.rawValue)] – \(stateDescription(model.models.state(of: descriptor.id)))\(loaded == descriptor.id ? ", loaded" : "")")
        lines.append("AI cleanup: \(settings.aiCleanupEnabled ? settings.cleanupEngine.displayName : "off") – Apple Intelligence: \(AppleFoundationModelProvider.availability.explanation)")
        lines.append("Mode: \(settings.defaultMode.displayName), adapt to app: \(settings.adaptToApplication)")
        lines.append("Shortcut: \(settings.shortcut.displayName) (\(settings.activationMode.displayName)), hotkey monitor: \(model.hotkeys.isRunning ? "running" : "stopped")")
        lines.append("Permissions: microphone \(model.permissions.microphone), accessibility \(model.permissions.accessibility)")
        lines.append("Microphone: \(model.microphoneName)")
        lines.append("Insertion: \(settings.insertionMethod.displayName)")
        lines.append("")
        lines.append("Recent latency:")
        let latencies = model.dictation.recentLatencies.prefix(10)
        if latencies.isEmpty { lines.append("  (none yet)") }
        for report in latencies {
            lines.append("  \(report.date.formatted(date: .omitted, time: .standard)) \(report.summary) [\(report.processor), \(report.insertionMethod ?? "?")]")
        }
        lines.append("")
        lines.append("Recent errors:")
        let errors = model.dictation.recentErrors
        if errors.isEmpty { lines.append("  (none)") }
        for error in errors {
            lines.append("  \(error.date.formatted(date: .omitted, time: .standard)) \(error.message)")
        }
        return lines.joined(separator: "\n")
    }

    private static func stateDescription(_ state: ModelLibrary.State) -> String {
        switch state {
        case .notDownloaded: "not downloaded"
        case .downloading(let progress): "downloading \(Int(progress * 100))%"
        case .downloaded(let size): "downloaded (\(formatDisk(size)))"
        case .failed(let message): "failed: \(message)"
        }
    }

    private static func format(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .memory)
    }

    private static func formatDisk(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    /// Free + inactive + purgeable pages.
    static func availableMemory() -> Int64 {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &stats) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return 0 }
        let pages = Int64(stats.free_count) + Int64(stats.inactive_count) + Int64(stats.purgeable_count)
        return pages * Int64(getpagesize())
    }
}
