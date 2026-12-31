import SwiftUI

/// The two boxes of the help form.
struct SupportFields: View {
    enum Field { case message, email }

    @Binding var message: String
    @Binding var email: String
    var field: FocusState<Field?>.Binding

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 8) {
                Text("What’s up?").font(.gabarito(17, .extraBold)).accessibilityHidden(true)
                TextField("Your message", text: $message, prompt: Text("Something’s broken, something’s missing, or you have an idea").foregroundStyle(Look.quietOnPanel), axis: .vertical)
                    .lineLimit(6...14)
                    .focused(field, equals: .message)
                    .modifier(SupportBox())
                if message.count >= SupportText.most || message.utf16.count > SupportText.mostPieces - 20 {
                    Text("That’s as long as it can be.").font(.gabarito(15)).foregroundStyle(Look.quiet)
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("Email, if you want an answer").font(.gabarito(17, .extraBold)).accessibilityHidden(true)
                TextField("Email, if you want an answer", text: $email, prompt: Text("Optional").foregroundStyle(Look.quietOnPanel))
                    .keyboardType(.emailAddress)
                    .textContentType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused(field, equals: .email)
                    .modifier(SupportBox())
                Text("We also get your app version, iOS version and iPhone model.").font(.gabarito(15)).foregroundStyle(Look.quiet)
            }
        }
    }
}
