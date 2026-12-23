import SwiftUI
import UniformTypeIdentifiers
import OriaCore

struct ApplicationsSettingsView: View {
    @Bindable var settings: SettingsStore
    let model: AppModel
    /// Running apps, read when the page appears and when apps launch or quit (not per render).
    @State private var running: [(bundleIdentifier: String, name: String)] = []

    private static let exclusions = ApplicationRules.builtInExclusions.sorted()

    init(model: AppModel) {
        self.model = model
        self.settings = model.settings
    }

    var body: some View {
        SettingsTab.applications.page {
            OriaSection(footer: settings.settings.applicationContextEnabled
                ? "Mail writes professionally; Slack and Messages like a message; Xcode, Cursor and Terminal in Developer mode. Your rules below take priority."
                : "Turn on “Use app context” in Privacy & History to adapt modes per app.")
            {
                OriaToggleRow("Adapt the mode to the app I’m using", isOn: $settings.settings.adaptToApplication)
                    .disabled(!settings.settings.applicationContextEnabled)
            }

            OriaSection("App Rules") {
                if settings.settings.applicationRules.isEmpty {
                    EmptyListView(symbol: "square.grid.2x2", title: "No app rules", message: "Choose a mode for a specific app, or turn Oria off in it.")
                        .frame(maxWidth: .infinity)
                }
                ForEach($settings.settings.applicationRules) { $rule in
                    ApplicationRuleRow(rule: $rule) {
                        settings.settings.applicationRules.removeAll { $0.bundleIdentifier == rule.bundleIdentifier }
                    }
                }
                HStack(spacing: 8) {
                    Menu {
                        ForEach(runningApps, id: \.bundleIdentifier) { app in
                            Button {
                                addRule(bundleIdentifier: app.bundleIdentifier, name: app.name)
                            } label: {
                                Label { Text(app.name) } icon: { Image(nsImage: AppIcon.image(for: app.bundleIdentifier, size: 16)) }
                            }
                        }
                    } label: {
                        Label("Add Running App", systemImage: "plus")
                            .font(.oria(12, .medium))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 5)
                            .overlay(Capsule().strokeBorder(.white.opacity(0.32), lineWidth: 1))
                            .contentShape(Capsule())
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    Button("Choose App…", action: chooseApp)
                        .buttonStyle(OriaButtonStyle(compact: true))
                    Spacer()
                }
                .oriaRowPadding()
            }

            OriaSection("Off by Default", footer: "Password managers are excluded, and Oria never types into password fields in any app. Add a rule above to override.") {
                ForEach(Self.exclusions, id: \.self) { bundle in
                    HStack(spacing: 10) {
                        Image(nsImage: AppIcon.image(for: bundle, size: 22))
                            .saturation(0)
                        Text(AppIcon.name(for: bundle)).font(.oria(13))
                        Spacer()
                        Text(AppIcon.isInstalled(bundle) ? "Off" : "Not installed")
                            .font(.oria(11.5))
                            .foregroundStyle(OriaTheme.tertiaryText)
                    }
                    .oriaRowPadding()
                }
            }
        }
        .onAppear {
            AppIcon.resetCache()
            refreshRunningApps()
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didLaunchApplicationNotification)) { _ in
            refreshRunningApps()
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didTerminateApplicationNotification)) { _ in
            refreshRunningApps()
        }
    }

    /// Running apps without a rule yet.
    private var runningApps: [(bundleIdentifier: String, name: String)] {
        let existing = Set(settings.settings.applicationRules.map(\.bundleIdentifier))
        return running.filter { !existing.contains($0.bundleIdentifier) }
    }

    private func refreshRunningApps() {
        running = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { app in
                guard let bundle = app.bundleIdentifier, bundle != Bundle.main.bundleIdentifier else { return nil }
                return (bundle, app.localizedName ?? bundle)
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private func chooseApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        guard panel.runModal() == .OK, let url = panel.url, let bundle = Bundle(url: url), let identifier = bundle.bundleIdentifier else { return }
        let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        addRule(bundleIdentifier: identifier, name: name)
    }

    private func addRule(bundleIdentifier: String, name: String) {
        guard !settings.settings.applicationRules.contains(where: { $0.bundleIdentifier == bundleIdentifier }) else { return }
        let suggested = ApplicationRules.builtInModes[bundleIdentifier]
        settings.settings.applicationRules.append(ApplicationRule(bundleIdentifier: bundleIdentifier, applicationName: name, mode: suggested))
    }
}

private struct ApplicationRuleRow: View {
    @Binding var rule: ApplicationRule
    let remove: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: AppIcon.image(for: rule.bundleIdentifier, size: 24))
                .saturation(0)
            Text(rule.applicationName).font(.oria(13, .medium))
            Spacer()
            OriaMenuPicker(selection: behavior, options: behaviorOptions)
            Button(action: remove) { Image(systemName: "minus") }
                .buttonStyle(OriaIconButtonStyle(size: 24))
                .help("Remove rule")
                .accessibilityLabel("Remove rule for \(rule.applicationName)")
        }
        .oriaRowPadding()
    }

    private var behaviorOptions: [(value: RuleBehavior, title: String)] {
        [(.defaultMode, "Default mode")] + DictationMode.allCases.map { (.mode($0), $0.displayName) } + [(.excluded, "Turn Oria off")]
    }

    private enum RuleBehavior: Hashable {
        case defaultMode
        case mode(DictationMode)
        case excluded
    }

    private var behavior: Binding<RuleBehavior> {
        Binding {
            if rule.isExcluded { return .excluded }
            if let mode = rule.mode { return .mode(mode) }
            return .defaultMode
        } set: { value in
            switch value {
            case .defaultMode:
                rule.isExcluded = false
                rule.mode = nil
            case .mode(let mode):
                rule.isExcluded = false
                rule.mode = mode
            case .excluded:
                rule.isExcluded = true
                rule.mode = nil
            }
        }
    }
}
