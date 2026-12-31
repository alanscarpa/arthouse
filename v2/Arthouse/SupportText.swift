import Foundation

/// What someone writes to us, and what goes along with it.
struct SupportMessage: Equatable {
    /// Stays the same when the same words are sent again, so they can't arrive twice.
    let id: String
    let text: String
    /// Only if they want an answer.
    let email: String?
    /// Like "2.0.16 (1)" and "Version 18.2 (Build 22C152)".
    let app: String
    let ios: String
}

/// The checks on the help form. Foundation only, so `tests/run.sh` can check them.
enum SupportText {
    static let most = 2_000

    static func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Catches a slip of the thumb. Only a mail that arrives proves an address.
    static func isEmail(_ text: String) -> Bool {
        text.count <= 254 && text.range(of: "^[^\\s@,;<>]+@[^\\s@,;<>.]+(\\.[^\\s@,;<>.]+)*\\.[^\\s@,;<>.]{2,}$", options: .regularExpression) != nil
    }
}
