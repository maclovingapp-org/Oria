#if DEBUG
    import SwiftUI
    import UniformTypeIdentifiers
    import OriaCore
    import OriaEngines

    /// Development-only window with live pipeline state. Not compiled into Release builds.
    struct DebugPanelView: View {
        let model: AppModel
        @State private var memory: Int64 = MemoryFootprint.current()
        @State private var loadedModel: SpeechModelID?
        @State private var status = ""

        var body: some View {
            Form {
                Section("State") {
                    LabeledContent("Phase", value: String(describing: model.dictation.phase))
                    LabeledContent("Active mode", value: model.dictation.activeMode.displayName)
                    LabeledContent("Frontmost app", value: ApplicationContext.frontmost().displayName)
                    LabeledContent("Input level") {
                        // The level isn't observed; sample it.
                        TimelineView(.periodic(from: .now, by: 1.0 / 15)) { _ in
                            ProgressView(value: Double(model.dictation.level)).frame(width: 160)
                        }
                    }
                    LabeledContent("Hotkey monitor", value: model.hotkeys.isRunning ? "Running" : "Stopped")
                    LabeledContent("Loaded speech model", value: loadedModel?.rawValue ?? "none")
                    LabeledContent("Memory footprint", value: ByteCountFormatter.string(fromByteCount: memory, countStyle: .memory))
                }
                if let last = model.dictation.lastDictation {
                    Section("Last dictation") {
                        LabeledContent("Raw") { Text(last.rawText).textSelection(.enabled) }
                        LabeledContent("Clean") { Text(last.text).textSelection(.enabled) }
                        LabeledContent("Audio", value: String(format: "%.2fs", last.latency.audioDuration))
                        LabeledContent("Start latency", value: LatencyReport.milliseconds(last.latency.startLatency))
                        LabeledContent("STT latency", value: LatencyReport.milliseconds(last.latency.speechLatency))
                        LabeledContent("Cleanup latency", value: LatencyReport.milliseconds(last.latency.processingLatency))
                        LabeledContent("Insertion latency", value: LatencyReport.milliseconds(last.latency.insertionLatency))
                        LabeledContent("Total (release → text)", value: LatencyReport.milliseconds(last.latency.totalLatency))
                        LabeledContent("Processor", value: last.latency.processor)
                        LabeledContent("Insertion method", value: last.latency.insertionMethod ?? "—")
                    }
                }
                Section("Tools") {
                    Button("Dictate From Audio File…", action: simulate)
                    Text("Runs the full pipeline on a file and inserts into the app that is frontmost 3 seconds later.")
                        .font(.oria(11)).foregroundStyle(.secondary)
                    if !status.isEmpty { Text(status).font(.oria(11)) }
                }
            }
            .formStyle(.grouped)
            .task {
                while !Task.isCancelled {
                    memory = MemoryFootprint.current()
                    loadedModel = await model.speech.loadedModel
                    try? await Task.sleep(for: .seconds(1))
                }
            }
        }

        private func simulate() {
            let panel = NSOpenPanel()
            panel.allowedContentTypes = [.audio]
            guard panel.runModal() == .OK, let url = panel.url else { return }
            do {
                let audio = try AudioFileLoader.load(url)
                status = "Switch to the target app… inserting in 3 seconds."
                NSApp.hide(nil)
                Task {
                    try? await Task.sleep(for: .seconds(3))
                    model.dictation.simulateDictation(audio: audio)
                    status = ""
                }
            } catch {
                status = error.localizedDescription
            }
        }
    }
#endif
