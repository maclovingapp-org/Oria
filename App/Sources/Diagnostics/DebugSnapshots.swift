#if DEBUG
    import AppKit
    import MaclovingOnboarding
    import SwiftUI
    import OriaCore

    /// Development only: renders Oria's windows off-screen to PNG files for design review,
    /// without showing anything on the user's display or taking focus.
    @MainActor
    enum DebugSnapshots {
        static func renderAll(model: AppModel, to directory: URL) async {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            // Every onboarding page, light and dark, for the owner's review before a release.
            _ = try? MaclovingOnboarding.writeSnapshots(to: directory.appendingPathComponent("onboarding")) {
                OriaOnboarding.pages(model: model)
            }
            for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", NSAppearance.Name.darkAqua)] {
                let look = NSAppearance(named: appearance)

                let settings = SettingsWindowController(model: model)
                if let window = settings.window {
                    window.appearance = look
                    // Let the sidebar list load before the first capture.
                    window.setFrameOrigin(NSPoint(x: -30_000, y: -30_000))
                    window.orderFrontRegardless()
                    try? await Task.sleep(for: .seconds(1.5))
                    logTables(in: window.contentView)
                    for tab in SettingsTab.allCases {
                        settings.select(tab)
                        await capture(window, to: directory.appendingPathComponent("settings-\(tab.rawValue)-\(name).png"))
                    }
                    window.orderOut(nil)
                }

                let history = makeWindow(size: NSSize(width: 760, height: 520), appearance: look) { HistoryView(model: model) }
                await capture(history, to: directory.appendingPathComponent("history-\(name).png"))
                history.orderOut(nil)

                let popover = makeWindow(size: NSSize(width: 300, height: 420), appearance: look, fitting: true) {
                    MenuPopoverView(model: model)
                }
                await capture(popover, to: directory.appendingPathComponent("popover-\(name).png"))
                popover.orderOut(nil)
            }
            OriaLog.logger(.app).info("Snapshots written to \(directory.path, privacy: .public)")
        }

        /// Logs table/outline views and their row counts (to tell capture artifacts from real gaps).
        static func logTables(in view: NSView?) {
            guard let view else { return }
            if let table = view as? NSTableView {
                OriaLog.logger(.app).info("Snapshot table \(String(describing: type(of: table)), privacy: .public) rows=\(table.numberOfRows) frame=\(NSStringFromRect(table.frame), privacy: .public) visible=\(!table.isHiddenOrHasHiddenAncestor)")
            }
            for subview in view.subviews { logTables(in: subview) }
        }

        static func makeWindow<Content: View>(
            size: NSSize, appearance: NSAppearance?, fitting: Bool = false, @ViewBuilder content: () -> Content
        ) -> NSWindow {
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = appearance
            let hosting = NSHostingController(rootView: content())
            window.contentViewController = hosting
            if fitting {
                hosting.view.layoutSubtreeIfNeeded()
                window.setContentSize(hosting.view.fittingSize)
            } else {
                window.setContentSize(size)
            }
            return window
        }

        /// Orders the window in far off-screen (never visible, never key), lets SwiftUI lay out,
        /// then draws the whole frame (title bar and toolbar included) into a PNG.
        static func capture(_ window: NSWindow, to url: URL) async {
            window.setFrameOrigin(NSPoint(x: -30_000, y: -30_000))
            window.orderFrontRegardless()
            try? await Task.sleep(for: .milliseconds(450))
            guard let frameView = window.contentView?.superview else { return }
            frameView.layoutSubtreeIfNeeded()
            guard let rep = frameView.bitmapImageRepForCachingDisplay(in: frameView.bounds) else { return }
            frameView.cacheDisplay(in: frameView.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: url)
        }
    }
#endif
