import SwiftUI

/// At the end of the shop, where someone lands who didn't find it.
struct SupportCard: View {
    let action: @MainActor () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: "bubble.left.and.bubble.right.fill").font(.system(.title2, weight: .bold)).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Help or ideas").font(.gabarito(24, .black))
                    Text("Broken? Missing? Tell us.").font(.gabarito(16)).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(.title3, weight: .black)).accessibilityHidden(true)
            }
            .padding(16)
            .background(Look.field, in: .rect(cornerRadius: 20))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, Look.side)
        .padding(.top, 32)
    }
}
