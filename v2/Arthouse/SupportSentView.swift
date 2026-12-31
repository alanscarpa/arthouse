import SwiftUI

/// After the help form has gone out.
struct SupportSentView: View {
    /// Nil when they didn't ask for an answer.
    let email: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: "checkmark.circle.fill").font(.system(.largeTitle, weight: .black)).accessibilityHidden(true)
            Text("Got it. Thanks!").font(.gabarito(24, .black))
            if let email { Text(verbatim: "If we have an answer, it goes to \(email).").font(.gabarito(17)) }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Look.green, in: .rect(cornerRadius: Look.corner))
        .foregroundStyle(.white)
        .accessibilityElement(children: .combine)
    }
}
