import SwiftUI

/// Every color, font and button style lives here, so the look can change without touching a screen.
/// Plain on purpose until the design is picked.
enum Look {
    static let accent = Color.primary
    static let page = Color(uiColor: .systemBackground)
    static let card = Color(uiColor: .secondarySystemBackground)
    static let gap: CGFloat = 12
    static let corner: CGFloat = 12
}

struct BigButton: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(Look.accent.opacity(enabled ? 1 : 0.3), in: .rect(cornerRadius: Look.corner))
            .foregroundStyle(Look.page)
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}
