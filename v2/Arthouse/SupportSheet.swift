import SwiftUI

/// Help and feature requests: a message, an email if they want an answer, and Send.
/// What they typed stays on the phone until it has been sent, also when they close the form.
struct SupportSheet: View {
    /// Shop or settings, for the counts.
    let place: String
    var send: (SupportMessage) async throws -> Void = SupportMail.send

    private static let oddEmail = "That email looks off. Fix it, or leave it empty."
    private enum Step: Equatable { case writing, sending, sent(email: String?) }

    @Environment(\.dismiss) private var dismiss
    @AppStorage("support.message") private var message = ""
    @AppStorage("support.email") private var email = ""
    @AppStorage("support.id") private var id = ""
    @State private var step = Step.writing
    @State private var trouble: String?
    @FocusState private var field: SupportFields.Field?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    Text("Help or ideas").headline(30).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button("Close", systemImage: "xmark") { dismiss() }.labelStyle(.iconOnly).buttonStyle(Pill()).disabled(step == .sending)
                }
                if case .sent(let email) = step {
                    SupportSentView(email: email)
                } else {
                    SupportFields(message: $message, email: $email, field: $field).disabled(step == .sending)
                }
            }
            .padding(.horizontal, Look.side)
            .padding(.vertical, 20)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 12) {
                if let trouble { SupportTrouble(words: trouble) }
                mainButton
            }
            .padding(.horizontal, Look.side)
            .padding(.vertical, 12)
            .background(Look.page)
        }
        .foregroundStyle(Look.ink)
        .background(Look.page)
        .presentationDetents([.large])
        .presentationCornerRadius(26)
        .interactiveDismissDisabled(step == .sending)
        .onAppear(perform: start)
        .trackScreen(.support)
        .onChange(of: message, edited)
        .onChange(of: email, edited)
    }

    @ViewBuilder private var mainButton: some View {
        if case .sent = step {
            Button("Done") { dismiss() }.buttonStyle(BigButton())
        } else {
            Button(action: submit) {
                if step == .sending {
                    HStack(spacing: 12) {
                        ProgressView().tint(Look.onButton)
                        Text("Sending")
                    }
                } else {
                    Text("Send")
                }
            }
            .buttonStyle(BigButton())
            .disabled(step == .sending || SupportText.trimmed(message).isEmpty)
        }
    }

    private func start() {
        Track.event(.supportOpened, ["place": place])
        field = .message
    }

    /// Other words are another message.
    private func edited() {
        id = ""
        trouble = nil
        let fits = SupportText.cut(message)
        if fits != message { message = fits }
    }

    private func submit() {
        guard step == .writing else { return }
        let address = SupportText.trimmed(email)
        guard address.isEmpty || SupportServer.isEmail(address) else {
            say(SupportSheet.oddEmail)
            field = .email
            return
        }
        if id.isEmpty { id = UUID().uuidString }
        let mail = SupportMessage(id: id, text: SupportText.trimmed(message), email: address.isEmpty ? nil : address)
        field = nil
        trouble = nil
        step = .sending
        Task { await Trace.tap("support message: sending") { await deliver(mail) } }
    }

    private func deliver(_ mail: SupportMessage) async {
        do {
            try await send(mail)
            PhoneLog.step("support message: sent", ["support": mail.id.lowercased()])
            Track.event(.supportSent, ["answer": mail.email != nil])
            message = ""
            email = ""
            step = .sent(email: mail.email)
            AccessibilityNotification.Announcement("Sent. Thank you.").post()
        } catch {
            step = .writing
            // The ID is in the server's log too. The words and the email are in neither.
            PhoneLog.fail("send support", error, ["support": mail.id.lowercased()])
            say(words(for: error as? SupportServer.Trouble ?? .serverDown))
        }
    }

    private func say(_ words: String) {
        trouble = words
        AccessibilityNotification.Announcement(words).post()
    }

    private func words(for trouble: SupportServer.Trouble) -> String {
        switch trouble {
        case .offline, .noProof: return "That didn’t send. Your message is still here. Check your connection and try again."
        case .oddEmail: return SupportSheet.oddEmail
        case .tooMany: return "We can’t take more messages today. Yours is still here for tomorrow."
        case .notSetUp where !SupportServer.isLive: return "This test build can’t send yet. Your message is still here."
        case .notSetUp, .refused, .notTrusted, .serverDown: return "That didn’t send, and it’s our fault. Your message is still here. Try again later."
        }
    }
}

#Preview("Sends") {
    SupportSheet(place: "shop") { _ in try await Task.sleep(for: .seconds(2)) }
}

#Preview("Offline") {
    SupportSheet(place: "shop") { _ in throw SupportServer.Trouble.offline }
}
