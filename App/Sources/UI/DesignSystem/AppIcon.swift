import AppKit

/// App icons and names by bundle identifier, cached: each lookup is a Launch Services query
/// plus an icon fetch, and History and Applications rows ask on every render.
@MainActor
enum AppIcon {
    private static var urls: [String: URL?] = [:]
    private static var images: [String: NSImage] = [:]

    /// Forgets cached lookups so newly installed or removed apps show correctly. Called when a
    /// page that shows app icons appears.
    static func resetCache() {
        urls.removeAll()
        images.removeAll()
    }

    static func url(for bundle: String) -> URL? {
        if let cached = urls[bundle] { return cached }
        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle)
        urls[bundle] = .some(url)
        return url
    }

    static func isInstalled(_ bundle: String) -> Bool { url(for: bundle) != nil }

    /// The same image instance for the same app and size, so SwiftUI doesn't redraw it.
    static func image(for bundle: String, size: CGFloat) -> NSImage {
        let key = "\(bundle)@\(size)"
        if let cached = images[key] { return cached }
        let image = url(for: bundle).map { NSWorkspace.shared.icon(forFile: $0.path) }
            ?? NSImage(systemSymbolName: "app.dashed", accessibilityDescription: nil) ?? NSImage()
        image.size = NSSize(width: size, height: size)
        images[key] = image
        return image
    }

    static func name(for bundle: String) -> String {
        guard let url = url(for: bundle) else {
            return bundle.split(separator: ".").last.map { String($0).capitalized } ?? bundle
        }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }
}
