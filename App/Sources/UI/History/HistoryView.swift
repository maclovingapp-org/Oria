import SwiftUI
import OriaCore

struct HistoryView: View {
    let model: AppModel
    @State private var records: [HistoryRecord] = []
    @State private var searchText = ""
    @State private var appFilter: String?
    @State private var modeFilter: DictationMode?
    @State private var dateFilter: DateFilter = .all
    @State private var applications: [(bundleIdentifier: String, name: String)] = []
    @State private var confirmClear = false
    /// More (older) records exist beyond those loaded.
    @State private var hasMore = false
    @State private var isLoadingMore = false

    private static let pageSize = 200

    enum DateFilter: String, CaseIterable, Identifiable {
        case all, today, week, month
        var id: String { rawValue }
        var title: String {
            switch self {
            case .all: "All Time"
            case .today: "Today"
            case .week: "Past 7 Days"
            case .month: "Past 30 Days"
            }
        }
        var since: Date? {
            switch self {
            case .all: nil
            case .today: Calendar.current.startOfDay(for: Date())
            case .week: Date().addingTimeInterval(-7 * 86_400)
            case .month: Date().addingTimeInterval(-30 * 86_400)
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.horizontal, 22)
                .padding(.top, 38)
                .padding(.bottom, 14)
            Rectangle().fill(OriaTheme.separator).frame(height: 1)
            if !model.settings.settings.historyEnabled {
                banner("History is off. New dictations aren’t saved.", action: "Turn On") {
                    model.settings.settings.historyEnabled = true
                }
            }
            if records.isEmpty {
                VStack(spacing: 12) {
                    if !isFiltering {
                        BrandOrb(size: 72)
                        Text("No dictations yet").font(.oria(17, .semibold))
                        Text("Hold \(model.settings.settings.shortcut.displayName) in any app and speak. Your dictations appear here — only on this Mac.")
                            .font(.oria(13))
                            .foregroundStyle(OriaTheme.secondaryText)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 340)
                    } else {
                        IconTile(symbol: "magnifyingglass", size: 44)
                        Text("No results").font(.oria(17, .semibold))
                        Text("Try a different search or filter.").font(.oria(13)).foregroundStyle(OriaTheme.secondaryText)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(records) { record in
                            HistoryRow(record: record, copy: { copy(record.finalText) }, reinsert: { reinsert(record.finalText) })
                                .contextMenu { actions(for: record) }
                                .onAppear { if record.id == records.last?.id { loadMore() } }
                        }
                    }
                    .padding(.vertical, 6)
                }
            }
        }
        .background(OriaBackground())
        .ignoresSafeArea()
        .oriaThemed()
        .task(id: queryKey) { await reload() }
        .task(id: model.history.revision) {
            applications = (try? await model.history.store?.applications()) ?? []
        }
        .onAppear { AppIcon.resetCache() }
        .confirmationDialog("Clear all dictation history?", isPresented: $confirmClear) {
            Button("Clear History", role: .destructive) { Task { await model.history.deleteAll() } }
        } message: {
            Text("This permanently deletes every saved dictation and recording from this Mac.")
        }
        .frame(minWidth: 600, minHeight: 380)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Text("History").font(.oria(22, .semibold))
                Spacer()
                TextField("Search dictations", text: $searchText)
                    .textFieldStyle(OriaFieldStyle(symbol: "magnifyingglass"))
                    .frame(width: 240)
                Button { confirmClear = true } label: { Image(systemName: "trash") }
                    .buttonStyle(OriaIconButtonStyle(size: 30))
                    .help("Clear all history")
                    .disabled(records.isEmpty && !isFiltering)
            }
            filters
        }
    }

    private var filters: some View {
        HStack(spacing: 8) {
            OriaMenuPicker(selection: $appFilter, options: [(String?.none, "All Apps")] + applications.map { (Optional($0.bundleIdentifier), $0.name) })
            OriaMenuPicker(selection: $modeFilter, options: [(DictationMode?.none, "All Modes")] + DictationMode.allCases.map { (Optional($0), $0.displayName) })
            OriaMenuPicker(selection: $dateFilter, options: DateFilter.allCases.map { ($0, $0.title) })
            Spacer()
            Text(hasMore ? "\(records.count)+ shown" : "\(records.count) shown").font(.oria(11.5)).foregroundStyle(OriaTheme.tertiaryText)
        }
    }

    @ViewBuilder
    private func actions(for record: HistoryRecord) -> some View {
        Button("Copy") { copy(record.finalText) }
        if let raw = record.rawText, raw != record.finalText {
            Button("Copy Unedited") { copy(raw) }
        }
        Button("Insert at Cursor") { reinsert(record.finalText) }
        if let url = model.history.audioURL(for: record) {
            Button("Show Recording in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        }
        Divider()
        Button("Delete", role: .destructive) { Task { await model.history.delete(record.id) } }
    }

    private func banner(_ text: String, action: String, perform: @escaping () -> Void) -> some View {
        HStack {
            NoticeText(text)
            Spacer()
            Button(action, action: perform).buttonStyle(OriaButtonStyle(kind: .primary, compact: true))
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 8)
        .background(Color.white.opacity(0.05))
    }

    private var queryKey: String {
        "\(searchText)|\(appFilter ?? "")|\(modeFilter?.rawValue ?? "")|\(dateFilter.rawValue)|\(model.history.revision)"
    }

    private var isFiltering: Bool {
        !searchText.isEmpty || appFilter != nil || modeFilter != nil || dateFilter != .all
    }

    private func query(before: Date? = nil) -> HistoryQuery {
        HistoryQuery(
            searchText: searchText, bundleIdentifier: appFilter, mode: modeFilter, since: dateFilter.since,
            limit: Self.pageSize, before: before)
    }

    /// Loads the first page. While typing, waits for a pause first: each keystroke cancels the
    /// previous task, so only the last query runs.
    private func reload() async {
        guard let store = model.history.store else { return }
        if !searchText.isEmpty {
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
        }
        let page = (try? await store.records(matching: query())) ?? []
        guard !Task.isCancelled else { return }
        records = page
        hasMore = page.count == Self.pageSize
    }

    /// Appends the next page when the last row scrolls into view.
    private func loadMore() {
        guard hasMore, !isLoadingMore, let store = model.history.store, let last = records.last else { return }
        isLoadingMore = true
        let request = query(before: last.createdAt)
        Task {
            defer { isLoadingMore = false }
            let page = (try? await store.records(matching: request)) ?? []
            // Ignore the page if the list was reloaded meanwhile.
            guard records.last?.id == last.id else { return }
            records += page
            hasMore = page.count == Self.pageSize
        }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    /// Hides Oria so focus returns to the previous app, then inserts.
    private func reinsert(_ text: String) {
        NSApp.hide(nil)
        Task {
            try? await Task.sleep(for: .milliseconds(300))
            model.dictation.reinsert(text)
        }
    }
}

private struct HistoryRow: View {
    let record: HistoryRecord
    var copy: () -> Void
    var reinsert: () -> Void
    @State private var isHovered = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Group {
                if let bundle = record.applicationBundleIdentifier, AppIcon.isInstalled(bundle) {
                    Image(nsImage: AppIcon.image(for: bundle, size: 28)).saturation(0)
                } else {
                    IconTile(symbol: "waveform", size: 28)
                }
            }
            .frame(width: 28, height: 28)

            VStack(alignment: .leading, spacing: 5) {
                Text(record.finalText)
                    .font(.oria(13))
                    .lineLimit(3)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 6) {
                    Text(record.createdAt.formatted(date: .abbreviated, time: .shortened))
                    if let app = record.applicationName { Text("·"); Text(app) }
                    Badge(text: record.mode.displayName)
                    Text(String(format: "%.1fs", record.duration))
                    Text("·")
                    Text(LatencyReport.milliseconds(record.totalLatency))
                        .help("Speech \(LatencyReport.milliseconds(record.speechLatency)), cleanup \(LatencyReport.milliseconds(record.processingLatency))")
                }
                .font(.oria(11))
                .foregroundStyle(OriaTheme.tertiaryText)
            }

            HStack(spacing: 6) {
                Button(action: copy) { Image(systemName: "doc.on.doc") }
                    .help("Copy")
                Button(action: reinsert) { Image(systemName: "text.insert") }
                    .help("Insert at cursor")
            }
            .buttonStyle(OriaIconButtonStyle(size: 26))
            .opacity(isHovered ? 1 : 0)
            .accessibilityHidden(!isHovered)
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 12)
        .background(Color.white.opacity(isHovered ? 0.04 : 0))
        .overlay(alignment: .bottom) {
            Rectangle().fill(OriaTheme.separator).frame(height: 1).padding(.leading, 62)
        }
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: "Copy", copy)
        .accessibilityAction(named: "Insert at Cursor", reinsert)
    }
}
