import SwiftUI

/// Yellow, like every place in the app where you type.
struct SupportBox: ViewModifier {
    func body(content: Content) -> some View {
        content
            .font(.gabarito(18, .bold))
            .padding(16)
            .frame(minHeight: 56)
            .background(Look.panel, in: .rect(cornerRadius: 16))
            .foregroundStyle(Look.onPanel)
    }
}
