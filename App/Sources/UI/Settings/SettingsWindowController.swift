import AppKit
import Observation
import SwiftUI

enum SettingsTab: String, CaseIterable, Identifiable {
    case general, dictation, ai, models, vocabulary, applications, privacy, advanced, about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: "General"
        case .dictation: "Dictation"
        case .ai: "AI Processing"
        case .models: "Models"
        case .vocabulary: "Dictionary"
        case .applications: "Applications"
        case .privacy: "Privacy & History"
        case .advanced: "Advanced"
        case .about: "About Oria"
        }
    }

    /// Shorter label for the sidebar.
    var sidebarTitle: String {
        switch self {
        case .privacy: "Privacy"
        case .ai: "AI"
        case .about: "About"
        default: title
        }
    }

    var subtitle: String {
        switch self {
        case .general: "Shortcut, startup and how Oria appears."
        case .dictation: "Microphone, language and how text is inserted."
        case .ai: "On-device cleanup, voice editing and writing modes."
        case .models: "Speech and AI models stored on this Mac."
        case .vocabulary: "Words Oria should always spell your way, and voice snippets."
        case .applications: "Modes and exclusions for individual apps."
        case .privacy: "What Oria stores, and nothing it sends."
        case .advanced: "Insertion, diagnostics and resets."
        case .about: "Speak naturally. Write clearly."
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape.fill"
        case .dictation: "mic.fill"
        case .ai: "sparkles"
        case .models: "cpu.fill"
        case .vocabulary: "character.book.closed.fill"
        case .applications: "square.grid.2x2.fill"
        case .privacy: "lock.shield.fill"
        case .advanced: "slider.horizontal.3"
        case .about: "circle"
        }
    }
}

/// Selected settings page, shared with the window controller so other parts of the app can
/// open a specific page.
@MainActor
@Observable
final class SettingsNavigation {
    var selection: SettingsTab = .general
}

/// Oria Settings: a custom sidebar beside the selected page, black and white throughout.
@MainActor
final class SettingsWindowController: NSWindowController {
    let navigation = SettingsNavigation()

    init(model: AppModel) {
        let root = SettingsRootView(model: model, navigation: navigation)
        let hosting = NSHostingController(rootView: root)
        let window = NSWindow(contentViewController: hosting)
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.title = "Oria Settings"
        window.backgroundColor = .black
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: 860, height: 620))
        window.contentMinSize = NSSize(width: 760, height: 500)
        window.setFrameAutosaveName("Oria.Settings")
        super.init(window: window)
        window.center()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    func select(_ tab: SettingsTab) {
        navigation.selection = tab
    }
}

struct SettingsRootView: View {
    let model: AppModel
    @Bindable var navigation: SettingsNavigation

    var body: some View {
        HStack(spacing: 0) {
            SettingsSidebar(selection: $navigation.selection)
                .frame(width: 204)
            Rectangle()
                .fill(OriaTheme.separator)
                .frame(width: 1)
            page(for: navigation.selection)
                .id(navigation.selection)
                .transition(.opacity)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .animation(.easeOut(duration: 0.18), value: navigation.selection)
        .background(OriaBackground())
        .ignoresSafeArea()
        .oriaThemed()
        .frame(minWidth: 760, minHeight: 500)
    }

    @ViewBuilder
    private func page(for tab: SettingsTab) -> some View {
        switch tab {
        case .general: GeneralSettingsView(model: model)
        case .dictation: DictationSettingsView(model: model)
        case .ai: AIProcessingSettingsView(model: model)
        case .models: ModelsSettingsView(model: model)
        case .vocabulary: DictionarySettingsView(model: model)
        case .applications: ApplicationsSettingsView(model: model)
        case .privacy: PrivacySettingsView(model: model)
        case .advanced: AdvancedSettingsView(model: model)
        case .about: AboutSettingsView(model: model)
        }
    }
}

/// The sidebar: the page list, with the voice line at the foot.
private struct SettingsSidebar: View {
    @Binding var selection: SettingsTab

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(SettingsTab.allCases) { tab in
                SidebarRow(tab: tab, isSelected: selection == tab) { selection = tab }
                if tab == .applications || tab == .advanced {
                    Rectangle().fill(OriaTheme.separator).frame(height: 1).padding(.vertical, 7).padding(.horizontal, 10)
                }
            }
            Spacer(minLength: 12)
            HStack(spacing: 8) {
                BrandOrb(size: 30)
                VStack(alignment: .leading, spacing: 0) {
                    Text("Oria").font(.oria(13, .semibold))
                    Text("On-device dictation").font(.oria(10.5)).foregroundStyle(OriaTheme.tertiaryText)
                }
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 16)
        }
        .padding(.horizontal, 12)
        .padding(.top, 52)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(OriaTheme.sidebar)
    }
}

private struct SidebarRow: View {
    let tab: SettingsTab
    let isSelected: Bool
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                IconTile(symbol: tab.symbol, size: 24, filled: isSelected)
                Text(tab.sidebarTitle)
                    .font(.oria(13, isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? OriaTheme.text : OriaTheme.secondaryText)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(.white.opacity(isSelected ? 0.09 : (isHovered ? 0.05 : 0)))
            }
            .contentShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityLabel(tab.title)
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
    }
}

extension SettingsTab {
    /// Wraps a page's sections in the standard header.
    @MainActor
    func page<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        SettingsPage(title: title, subtitle: subtitle, symbol: symbol, content: content)
    }
}
