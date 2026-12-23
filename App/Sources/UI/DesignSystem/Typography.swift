import CoreText
import SwiftUI

/// Oria's only typeface: Space Grotesk (SIL OFL 1.1, bundled in Resources/Fonts).
enum OriaFonts {
    /// Registers the bundled fonts for this process. Call once, before any UI is built.
    static func register() {
        let urls = (Bundle.main.urls(forResourcesWithExtension: "ttf", subdirectory: nil) ?? [])
            + (Bundle.main.urls(forResourcesWithExtension: "ttf", subdirectory: "Fonts") ?? [])
        for url in urls where url.lastPathComponent.hasPrefix("SpaceGrotesk") {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }

    /// PostScript name of the bundled face closest to `weight`.
    static func name(for weight: Font.Weight) -> String {
        switch weight {
        case .ultraLight, .thin, .light: "SpaceGrotesk-Light"
        case .medium: "SpaceGrotesk-Medium"
        case .semibold: "SpaceGrotesk-SemiBold"
        case .bold, .heavy, .black: "SpaceGrotesk-Bold"
        default: "SpaceGrotesk-Regular"
        }
    }
}

extension Font {
    /// Space Grotesk at `size` points and `weight`.
    static func oria(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .custom(OriaFonts.name(for: weight), fixedSize: size)
    }
}
