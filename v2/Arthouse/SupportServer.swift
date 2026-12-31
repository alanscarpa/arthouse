import FirebaseAppCheck
import FirebaseCore
import Foundation
import os

/// The one way every one of Alan's apps sends its support and feature request form. The same file
/// in each app, but for two lines here: `app`, and `address`, which waits. The standard: neural-currents, `skills/app-support/SKILL.md`.
///
/// It posts to one small server they all share. Where the message ends up, and the mail key, are
/// that server's business: neither is in the app.
nonisolated enum SupportServer {
    /// This app's name in the server's list, `tools/support-server/functions/apps.js`.
    static let app = "arthouse"

    /// Nil until the server is up and the name in its address is ours. Until then nobody's words go anywhere,
    /// release builds leave the form out, and this public repo doesn't name an address someone else could take.
    private static let address: URL? = nil
    static var isLive: Bool { address != nil }

    /// How much the form lets someone type.
    static let mostLetters = 4000

    /// Why it didn't go. The number is what Crashlytics and `action_failed` get.
    nonisolated enum Trouble: Int, Error {
        /// Firebase isn't in this build.
        case notSetUp = 1
        /// No App Check token, often because there's no connection.
        case noProof = 2
        case offline = 3
        case oddEmail = 4
        case refused = 400
        case notTrusted = 401
        case tooMany = 429
        case serverDown = 500
    }

    /// Returns once the mail service has taken the message. In every other case it throws a `Trouble`,
    /// so nothing is "sent" that wasn't. Gives up by itself in about half a minute.
    ///
    /// - id: a UUID the form makes once per message and keeps for every try of the same words. The
    ///   same ID twice is still one mail. New words or another email need a new ID.
    /// - email: nil when they left the box empty.
    static func send(id: String, message: String, email: String?) async throws {
        let id = id.lowercased()
        console.info("support \(id, privacy: .public)")
        guard FirebaseApp.app() != nil, let url = address else { throw Trouble.notSetUp }

        // Proof that this is the real app. The server turns away everything else.
        let proof: String
        do {
            proof = try await AppCheck.appCheck().token(forcingRefresh: false).token
        } catch {
            throw Trouble.noProof
        }

        var request = URLRequest(url: url, timeoutInterval: 25)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(proof, forHTTPHeaderField: "X-Firebase-AppCheck")
        request.httpBody = try JSONEncoder().encode(Letter(
            app: app, id: id, message: message, email: email, version: version, system: system, phone: phone
        ))

        let data: Data, response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw Trouble.offline
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status != 200 else { return }
        if (try? JSONDecoder().decode(Refusal.self, from: data))?.reason == "not_an_email" { throw Trouble.oddEmail }
        throw Trouble(rawValue: status) ?? .serverDown
    }

    /// The same rule as the server's.
    static func isEmail(_ text: String) -> Bool {
        text.utf16.count <= 254 && text.range(
            of: #"^[^\s@<>"',;:\\()\[\]]{1,64}@([A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.)+[A-Za-z]{2,63}$"#,
            options: .regularExpression
        ) != nil
    }

    private nonisolated struct Letter: Encodable {
        let app, id, message: String
        let email: String?
        let version, system, phone: String
    }

    private nonisolated struct Refusal: Decodable { let reason: String }

    // What goes along by itself. The form says so, and so does the privacy page. Nothing else is added.

    private static var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))"
    }

    private static var system: String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return "iOS \(version.majorVersion).\(version.minorVersion)"
    }

    /// Apple's name for the model, like "iPhone18,1".
    private static var phone: String {
        var facts = utsname()
        uname(&facts)
        return withUnsafeBytes(of: &facts.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }

    /// The message's ID, on this phone only. The server's log and the mail carry the same one.
    private static let console = Logger(subsystem: Bundle.main.bundleIdentifier ?? "app", category: "support")
}
