import Foundation

/// Sends the help form on its way. The one piece to replace once the shared way to send is there:
/// fill in `send`, turn on `isConnected`. Everything else stays as it is.
///
/// `send` throws `Backend.Failure.offline` without a connection, and `Backend.Failure.said` when the
/// server says no. It never logs the message or the email.
enum SupportMail {
    static let isConnected = false

    /// Until it can send, only our own test builds show the form.
    static var isShown: Bool {
        #if DEBUG
        return true
        #else
        return isConnected
        #endif
    }

    struct NotConnected: Error {}

    static func send(_ message: SupportMessage) async throws {
        throw NotConnected()
    }
}
