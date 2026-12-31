import Foundation

/// Between the help form and `SupportServer`, the part every app shares.
enum SupportMail {
    /// Returns once it's really on its way. Otherwise throws a `SupportServer.Trouble`.
    static func send(_ message: SupportMessage) async throws {
        try await SupportServer.send(id: message.id, message: message.text, email: message.email)
    }
}
