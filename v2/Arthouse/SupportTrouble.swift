import SwiftUI

/// What went wrong with the help form, right above Send so the keyboard can't hide it.
struct SupportTrouble: View {
    let words: String

    var body: some View {
        Label(words, systemImage: "exclamationmark.triangle.fill")
            .font(.gabarito(17, .bold))
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Look.orange, in: .rect(cornerRadius: Look.small))
            .foregroundStyle(Look.onOrange)
    }
}
