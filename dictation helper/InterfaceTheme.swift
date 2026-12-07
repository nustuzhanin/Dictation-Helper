import SwiftUI

/// Shared colors and geometry from the approved light layout.
enum UITheme {
    static let surface = Color.white
    static let surfaceSecondary = Color(hex: 0xEEF1F4)
    static let foreground = Color(hex: 0x202733)
    static let muted = Color(hex: 0x556173)
    static let control = Color(hex: 0xE9EDF2)
    static let accent = Color(hex: 0x245EAF)
    static let accentHover = Color(hex: 0x1C519A)
    static let danger = Color(hex: 0xB42D42)
    static let border = Color(hex: 0xDCE2E9)
    static let separator = Color(hex: 0xE7EBF0)
    static let accentSoft = Color(hex: 0xEDF4FF)
    static let accentBorder = Color(hex: 0x9FB9DF)
    static let dangerSoft = danger.opacity(0.10)

    static let fieldRadius: CGFloat = 12
    static let controlRadius: CGFloat = 8

    static let panelTint = Color(hex: 0xF8F9FB)
    static let menuBorder = Color(hex: 0xD8E0E9)
    static let menuHover = Color(hex: 0x4E6279).opacity(0.08)
    static let menuFieldFill = Color.white.opacity(0.72)
    static let menuFieldBorder = Color(hex: 0xCED7E3)

    static let desktop = Color(hex: 0xE9EEF5)
    static let desktopBar = Color(hex: 0xF6F8FB)
    static let desktopBorder = Color(hex: 0xDCE3ED)
}

private extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}

enum DesignIcon: String {
    case mic = "DesignMic"
    case settings = "DesignSettings"
    case search = "DesignSearch"
    case clear = "DesignClear"
    case copy = "DesignCopy"
    case delete = "DesignDelete"

    var image: Image { Image(rawValue).renderingMode(.template) }

    func view(size: CGFloat = 14) -> some View {
        image.resizable().scaledToFit().frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

extension View {
    func uiThemeField(height: CGFloat = 32, isFocused: Bool = false) -> some View {
        font(.system(size: 12, weight: .medium))
            .foregroundStyle(UITheme.foreground)
            .padding(.horizontal, 8)
            .frame(minHeight: height)
            .background(UITheme.surface, in: RoundedRectangle(cornerRadius: UITheme.controlRadius))
            .overlay {
                RoundedRectangle(cornerRadius: UITheme.controlRadius)
                    .strokeBorder(
                        isFocused ? UITheme.accent : UITheme.border,
                        lineWidth: isFocused ? 2 : 1
                    )
                    .allowsHitTesting(false)
            }
    }
}

struct DialogButton: View {
    enum Style {
        case primary
        case secondary
        case quiet
    }

    let title: String
    var style: Style = .secondary
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: style == .primary ? .semibold : .medium))
                .foregroundStyle(foreground)
                .padding(.horizontal, style == .quiet ? 6 : 12)
                .frame(minHeight: 32)
                .background(background, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay {
                    if style == .secondary {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(UITheme.border, lineWidth: 1)
                    }
                }
                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .opacity(isEnabled ? 1 : 0.5)
    }

    private var foreground: Color {
        switch style {
        case .primary: return .white
        case .secondary: return UITheme.foreground
        case .quiet: return isHovered ? UITheme.foreground : UITheme.muted
        }
    }

    private var background: Color {
        switch style {
        case .primary:
            return isHovered ? UITheme.accentHover : UITheme.accent
        case .secondary:
            return isHovered ? UITheme.control : UITheme.surface
        case .quiet:
            return isHovered ? UITheme.control.opacity(0.7) : .clear
        }
    }
}
