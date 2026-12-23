import SwiftUI

/// Layout metrics shared by every screen (colours and controls live in `OriaTheme`).
enum OriaStyle {
    /// Standard page insets.
    static let pagePadding: CGFloat = 28
}

/// A line icon: a white symbol inside a thin grey ring, echoing the voice line.
struct IconTile: View {
    var symbol: String
    var size: CGFloat = 26
    /// Filled (white disc, black symbol) for emphasis, such as a selected item.
    var filled = false

    var body: some View {
        ZStack {
            Circle()
                .fill(filled ? Color.white : Color.clear)
                .overlay(Circle().strokeBorder(filled ? Color.white : OriaTheme.ring, lineWidth: max(1, size * 0.045)))
            Image(systemName: symbol)
                .font(.system(size: size * 0.42, weight: .medium))
                .foregroundStyle(filled ? Color.black : Color.white)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Title block at the top of a settings page.
struct PageHeader: View {
    var title: String
    var subtitle: String
    var symbol: String

    var body: some View {
        HStack(spacing: 14) {
            IconTile(symbol: symbol, size: 44)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.oria(22, .semibold))
                    .foregroundStyle(OriaTheme.text)
                Text(subtitle)
                    .font(.oria(13))
                    .foregroundStyle(OriaTheme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// A settings page: header over a scrolling column of `OriaSection`s.
struct SettingsPage<Content: View>: View {
    var title: String
    var subtitle: String
    var symbol: String
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                PageHeader(title: title, subtitle: subtitle, symbol: symbol)
                    .padding(.bottom, 2)
                content
            }
            .padding(.horizontal, OriaStyle.pagePadding)
            .padding(.top, 34)
            .padding(.bottom, 30)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
    }
}

/// A small outlined capsule label ("Recommended", "In use"). `filled` inverts it.
struct Badge: View {
    var text: String
    var symbol: String?
    var filled = false

    var body: some View {
        HStack(spacing: 3) {
            if let symbol { Image(systemName: symbol).font(.system(size: 8.5, weight: .bold)) }
            Text(text)
        }
        .font(.oria(10.5, .semibold))
        .foregroundStyle(filled ? Color.black : OriaTheme.secondaryText)
        .padding(.horizontal, 7)
        .padding(.vertical, 2)
        .background(Capsule().fill(filled ? Color.white : Color.clear))
        .overlay(Capsule().strokeBorder(filled ? Color.white : Color.white.opacity(0.28), lineWidth: 1))
        .fixedSize()
    }
}

/// Footnote text used under sections.
struct FootnoteText: View {
    var text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.oria(11.5))
            .foregroundStyle(OriaTheme.tertiaryText)
            .lineSpacing(1.5)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// A notice line for problems and cautions: monochrome, marked by its symbol.
struct NoticeText: View {
    var text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Label {
            Text(text).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "exclamationmark.circle")
        }
        .font(.oria(11.5, .medium))
        .foregroundStyle(OriaTheme.text)
    }
}
