import Foundation

/// What someone writes to us. Their app version, iOS version and iPhone model go along (`SupportServer`).
struct SupportMessage: Equatable {
    /// Stays the same when the same words are sent again, so they can't arrive twice.
    let id: String
    let text: String
    /// Only if they want an answer.
    let email: String?
}

/// The words on the help form. Foundation only, so `tests/run.sh` can check it.
enum SupportText {
    /// Letters, as someone counts them.
    static let most = 4_000
    /// The server counts smaller pieces: one emoji can be a dozen of them.
    static let mostPieces = 8_000

    static func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// As much of it as the server takes. Never half an emoji.
    static func cut(_ text: String) -> String {
        guard text.utf16.count > most else { return text }
        var pieces = 0
        var end = text.startIndex
        for (count, at) in text.indices.enumerated() {
            pieces += text[at].utf16.count
            if count >= most || pieces > mostPieces { return String(text[..<end]) }
            end = text.index(after: at)
        }
        return text
    }
}
