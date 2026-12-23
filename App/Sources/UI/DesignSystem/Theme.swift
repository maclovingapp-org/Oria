import SwiftUI

/// Oria's monochrome theme: white lines and type on black, flat fills, hairline borders.
/// No colour and no gradients; emphasis comes from contrast (solid white vs. outline).
enum OriaTheme {
    static let background = Color.black
    static let sidebar = Color(white: 0.035)

    // Text.
    static let text = Color.white
    static let secondaryText = Color.white.opacity(0.62)
    static let tertiaryText = Color.white.opacity(0.40)

    // Lines and surfaces.
    static let ring = Color(white: 0.30)                  // the orb's outer ring
    static let card = Color.white.opacity(0.045)
    static let cardBorder = Color.white.opacity(0.14)
    static let separator = Color.white.opacity(0.08)
    static let field = Color.white.opacity(0.06)

    static let cardRadius: CGFloat = 14
    static let hairline: CGFloat = 1
}

// MARK: - Background

/// The flat black field every Oria window sits on.
struct OriaBackground: View {
    var body: some View {
        OriaTheme.background
            .ignoresSafeArea()
            .accessibilityHidden(true)
    }
}

extension View {
    /// Applies the theme's defaults (white type on black) to a window's content.
    func oriaThemed() -> some View {
        self
            .font(.oria(13))
            .foregroundStyle(OriaTheme.text)
            .tint(.white)
            .environment(\.colorScheme, .dark)
    }

    /// A flat card with a hairline border.
    func oriaCard(radius: CGFloat = OriaTheme.cardRadius, fill: Color = OriaTheme.card) -> some View {
        background {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(fill)
                .overlay {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(OriaTheme.cardBorder, lineWidth: OriaTheme.hairline)
                }
        }
    }
}

// MARK: - Sections and rows

/// A titled group of rows on a card, with an optional footnote.
struct OriaSection<Content: View>: View {
    var title: String?
    var footer: String?
    @ViewBuilder var content: Content

    init(_ title: String? = nil, footer: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.footer = footer
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                Text(title.uppercased())
                    .font(.oria(10.5, .semibold))
                    .kerning(1.0)
                    .foregroundStyle(OriaTheme.tertiaryText)
                    .padding(.leading, 4)
                    .accessibilityAddTraits(.isHeader)
            }
            VStack(alignment: .leading, spacing: 0) {
                content
            }
            .clipShape(RoundedRectangle(cornerRadius: OriaTheme.cardRadius, style: .continuous))
            .oriaCard()
            if let footer {
                FootnoteText(footer)
                    .padding(.horizontal, 4)
            }
        }
    }
}

/// A row in a `OriaSection`: title and optional detail on the left, a control on the right.
/// Rows draw a hairline above themselves (clipped away on the first row).
struct OriaRow<Trailing: View>: View {
    var title: String
    var detail: String?
    var symbol: String?
    @ViewBuilder var trailing: Trailing

    init(_ title: String, detail: String? = nil, symbol: String? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.detail = detail
        self.symbol = symbol
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            if let symbol {
                IconTile(symbol: symbol, size: 26)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.oria(13, .medium))
                    .foregroundStyle(OriaTheme.text)
                if let detail {
                    Text(detail)
                        .font(.oria(11.5))
                        .foregroundStyle(OriaTheme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing
        }
        .padding(.horizontal, 16)
        .padding(.vertical, detail == nil ? 11 : 12)
        .frame(minHeight: 46)
        .oriaRowSeparator()
    }
}

extension OriaRow where Trailing == EmptyView {
    init(_ title: String, detail: String? = nil, symbol: String? = nil) {
        self.init(title, detail: detail, symbol: symbol) { EmptyView() }
    }
}

extension View {
    /// A padded free-form row inside a `OriaSection`.
    func oriaRowPadding() -> some View {
        padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .oriaRowSeparator()
    }

    /// The hairline between rows. Drawn just above the row so the first row's is clipped by
    /// the card.
    func oriaRowSeparator(inset: CGFloat = 16) -> some View {
        overlay(alignment: .top) {
            Rectangle()
                .fill(OriaTheme.separator)
                .frame(height: 1)
                .padding(.leading, inset)
                .offset(y: -1)
                .allowsHitTesting(false)
        }
    }
}

/// A toggle as a full row.
struct OriaToggleRow: View {
    var title: String
    var detail: String?
    var symbol: String?
    @Binding var isOn: Bool
    @Environment(\.isEnabled) private var isEnabled

    init(_ title: String, detail: String? = nil, symbol: String? = nil, isOn: Binding<Bool>) {
        self.title = title
        self.detail = detail
        self.symbol = symbol
        self._isOn = isOn
    }

    var body: some View {
        OriaRow(title, detail: detail, symbol: symbol) {
            Toggle(title, isOn: $isOn)
                .labelsHidden()
                .toggleStyle(OriaSwitchStyle())
        }
        .opacity(isEnabled ? 1 : 0.45)
        .contentShape(Rectangle())
        .onTapGesture { if isEnabled { isOn.toggle() } }
    }
}

// MARK: - Controls

/// A line-drawn switch: an outlined track when off, solid white with a black knob when on.
/// Draws only the switch; the row around it shows the label (the label still names it for
/// VoiceOver).
struct OriaSwitchStyle: ToggleStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) {
            ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                Capsule()
                    .fill(configuration.isOn ? Color.white : Color.clear)
                    .overlay(Capsule().strokeBorder(configuration.isOn ? Color.white : Color.white.opacity(0.35), lineWidth: 1.5))
                    .frame(width: 38, height: 22)
                Circle()
                    .fill(configuration.isOn ? Color.black : Color.white.opacity(0.85))
                    .frame(width: 14, height: 14)
                    .padding(4)
            }
            .frame(width: 38, height: 22)
            .animation(.spring(response: 0.26, dampingFraction: 0.8), value: configuration.isOn)
            .opacity(isEnabled ? 1 : 0.45)
            .contentShape(Capsule())
            .onTapGesture { if isEnabled { configuration.isOn.toggle() } }
            .accessibilityRepresentation {
                Toggle(isOn: configuration.$isOn) { configuration.label }
            }
        }
    }
}

/// A square line checkbox.
struct OriaCheckboxStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(configuration.isOn ? Color.white : Color.clear)
                        .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(.white.opacity(configuration.isOn ? 1 : 0.4), lineWidth: 1.5))
                    if configuration.isOn {
                        Image(systemName: "checkmark").font(.system(size: 9, weight: .heavy)).foregroundStyle(.black)
                    }
                }
                .frame(width: 16, height: 16)
                configuration.label
            }
        }
        .buttonStyle(.plain)
    }
}

/// Oria buttons: `primary` is solid white with black text; `secondary` is an outline;
/// `destructive` is a heavier outline.
struct OriaButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary, destructive }
    var kind: Kind = .secondary
    var compact = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.oria(compact ? 12 : 13, kind == .primary || kind == .destructive ? .semibold : .medium))
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(kind == .primary ? Color.black : Color.white)
            .padding(.horizontal, compact ? 11 : 16)
            .padding(.vertical, compact ? 5 : 7)
            .background { background(pressed: configuration.isPressed) }
            .contentShape(Capsule())
            .opacity(isEnabled ? 1 : 0.38)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }

    @ViewBuilder
    private func background(pressed: Bool) -> some View {
        switch kind {
        case .primary:
            Capsule().fill(Color.white.opacity(pressed ? 0.8 : 1))
        case .secondary:
            Capsule()
                .fill(Color.white.opacity(pressed ? 0.14 : 0.0001))
                .overlay(Capsule().strokeBorder(.white.opacity(0.32), lineWidth: 1))
        case .destructive:
            Capsule()
                .fill(Color.white.opacity(pressed ? 0.14 : 0.0001))
                .overlay(Capsule().strokeBorder(.white.opacity(0.85), lineWidth: 1.5))
        }
    }
}

/// A round outlined icon button.
struct OriaIconButtonStyle: ButtonStyle {
    var size: CGFloat = 28
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.oria(size * 0.42, .medium))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Circle().fill(.white.opacity(configuration.isPressed ? 0.16 : 0.0001)))
            .overlay(Circle().strokeBorder(.white.opacity(0.28), lineWidth: 1))
            .contentShape(Circle())
            .opacity(isEnabled ? 1 : 0.38)
    }
}

extension ButtonStyle where Self == OriaButtonStyle {
    static var oriaPrimary: OriaButtonStyle { OriaButtonStyle(kind: .primary) }
    static var oriaSecondary: OriaButtonStyle { OriaButtonStyle(kind: .secondary) }
}

/// A segmented control: an outlined track with a sliding white thumb.
struct OriaSegmented<Value: Hashable>: View {
    @Binding var selection: Value
    var options: [(value: Value, title: String)]
    @Namespace private var namespace

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.value) { option in
                let selected = option.value == selection
                Button {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) { selection = option.value }
                } label: {
                    Text(option.title)
                        .font(.oria(12, selected ? .semibold : .medium))
                        .foregroundStyle(selected ? Color.black : OriaTheme.secondaryText)
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .frame(maxWidth: .infinity)
                        .background {
                            if selected {
                                Capsule().fill(Color.white)
                                    .matchedGeometryEffect(id: "thumb", in: namespace)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(3)
        .overlay(Capsule().strokeBorder(.white.opacity(0.22), lineWidth: 1))
        .fixedSize()
    }
}

/// A pop-up choice with an outlined capsule label.
struct OriaMenuPicker<Value: Hashable>: View {
    @Binding var selection: Value
    var options: [(value: Value, title: String)]

    var body: some View {
        Menu {
            ForEach(options, id: \.value) { option in
                Button {
                    selection = option.value
                } label: {
                    if option.value == selection {
                        Label(option.title, systemImage: "checkmark")
                    } else {
                        Text(option.title)
                    }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text(options.first { $0.value == selection }?.title ?? "")
                    .font(.oria(12.5, .medium))
                    .lineLimit(1)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(OriaTheme.secondaryText)
            }
            .foregroundStyle(OriaTheme.text)
            .padding(.leading, 12)
            .padding(.trailing, 10)
            .padding(.vertical, 6)
            .overlay(Capsule().strokeBorder(.white.opacity(0.28), lineWidth: 1))
            .contentShape(Capsule())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
    }
}

/// A text field in an outlined well.
struct OriaFieldStyle: TextFieldStyle {
    var symbol: String?

    func _body(configuration: TextField<Self._Label>) -> some View {
        HStack(spacing: 7) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(OriaTheme.tertiaryText)
            }
            configuration
                .textFieldStyle(.plain)
                .font(.oria(13))
                .foregroundStyle(OriaTheme.text)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(OriaTheme.field))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(.white.opacity(0.18), lineWidth: 1))
    }
}

/// A thin line progress bar.
struct OriaProgressBar: View {
    var value: Double

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.16))
                Capsule().fill(.white)
                    .frame(width: max(4, proxy.size.width * CGFloat(min(max(value, 0), 1))))
            }
        }
        .frame(height: 3)
        .animation(.easeOut(duration: 0.25), value: value)
        .accessibilityElement()
        .accessibilityValue("\(Int(value * 100)) percent")
    }
}
