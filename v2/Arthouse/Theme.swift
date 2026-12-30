import SwiftUI

/// The Loud look. Every color, font and button style lives here: yellow for prices and actions, black
/// type, white behind the rows. The picture on the wall stays the loudest thing, so yellow stays off it.
enum Look {
    private static func pair(_ light: UInt32, _ dark: UInt32) -> Color {
        func make(_ hex: UInt32) -> UIColor {
            UIColor(red: CGFloat(hex >> 16) / 255, green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
        }
        return Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? make(dark) : make(light) })
    }

    static let panel = pair(0xFFD84A, 0x2B2309)
    static let onPanel = pair(0x17130F, 0xFFF6DA)
    static let quietOnPanel = pair(0x54471C, 0xDCC98E)
    static let tile = pair(0xFFFFFF, 0x40350F)
    static let button = pair(0x17130F, 0xFFD84A)
    static let onButton = pair(0xFFD84A, 0x17130F)
    static let page = pair(0xFFFFFF, 0x17130F)
    static let ink = pair(0x17130F, 0xFFF8E4)
    static let quiet = pair(0x6A6256, 0xC9BFA6)
    static let field = pair(0xF3EFE6, 0x2A251C)
    /// The same in light and dark.
    static let orange = pair(0xFF4F2E, 0xFF4F2E)
    static let onOrange = pair(0x17130F, 0x17130F)
    static let green = pair(0x12855A, 0x12855A)
    static let blue = pair(0x2F5BFF, 0x2F5BFF)
    static let line = pair(0x21E06B, 0x21E06B)
    /// Behind the poster on the cards on top of the shop.
    static let cards = [pair(0x7A4BE0, 0x7A4BE0), blue, orange]
    static let ranks = [orange, blue, green, pair(0xFF9A3D, 0xFF9A3D), pair(0x7A4BE0, 0x9B75F0)]

    /// Behind and on a genre's tab.
    static func genre(_ id: String) -> (back: Color, text: Color) {
        let dark = pair(0x17130F, 0x17130F), white = pair(0xFFFFFF, 0xFFFFFF)
        switch id {
        case "funny": return (orange, dark)
        case "abstract": return (blue, white)
        case "words": return (pair(0xFFD84A, 0xFFD84A), dark)
        case "animals", "flowers": return (pair(0xFFB3D9, 0xFFB3D9), dark)
        case "snacks": return (green, white)
        case "nature": return (pair(0x8ED1FF, 0x8ED1FF), dark)
        case "japan": return (pair(0xC8283C, 0xC8283C), white)
        case "space": return (pair(0xC9B8FF, 0xC9B8FF), dark)
        case "retro": return (pair(0xFF9A3D, 0xFF9A3D), dark)
        case "famous": return (pair(0x7A4BE0, 0x7A4BE0), white)
        default: return (button, onButton)
        }
    }

    static let side: CGFloat = 18
    static let corner: CGFloat = 18
    static let small: CGFloat = 14
}

extension Font {
    enum Heft: String { case medium = "Medium", bold = "Bold", extraBold = "ExtraBold", black = "Black" }

    /// Gabarito, in Fonts/. Grows with the phone's text size, up to a point the root view sets.
    static func gabarito(_ size: CGFloat, _ heft: Heft = .medium) -> Font {
        .custom("Gabarito-\(heft.rawValue)", size: size, relativeTo: size > 30 ? .largeTitle : size > 19 ? .title2 : .body)
    }
}

/// 58 high, corners 18. The main one is ink with yellow type.
struct BigButton: ButtonStyle {
    enum Kind { case main, tile, page, yes, no }
    var kind = Kind.main
    @Environment(\.isEnabled) private var enabled

    private var colors: (Color, Color) {
        switch kind {
        case .main: return (Look.button, Look.onButton)
        case .tile: return (Look.tile, Look.onPanel)
        case .page: return (Look.field, Look.ink)
        case .yes: return (Look.green, .white)
        case .no: return (Look.orange, Look.onOrange)
        }
    }

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.gabarito(20, .extraBold))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 58)
            .background(colors.0, in: .rect(cornerRadius: Look.corner))
            .foregroundStyle(colors.1)
            .opacity(enabled ? (configuration.isPressed ? 0.75 : 1) : 0.45)
    }
}

/// 46 high, for the top of a picture.
struct Pill: ButtonStyle {
    var onPanel = true

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.gabarito(17, .extraBold))
            .lineLimit(1)
            .padding(.horizontal, 13)
            .frame(minWidth: 46, minHeight: 46)
            .background(onPanel ? Look.panel : Look.page.opacity(0.94), in: .rect(cornerRadius: Look.small))
            .foregroundStyle(onPanel ? Look.onPanel : Look.ink)
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}

/// A square button with only a picture on it.
struct IconButton: ButtonStyle {
    var on = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .labelStyle(.iconOnly)
            .font(.system(size: 22, weight: .bold))
            .frame(width: 58, height: 58)
            .background(Look.tile, in: .rect(cornerRadius: Look.corner))
            .foregroundStyle(on ? Look.orange : Look.onPanel)
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}

extension View {
    /// A big headline, set tight.
    func headline(_ size: CGFloat) -> some View { font(.gabarito(size, .black)).tracking(-size * 0.02) }
}
