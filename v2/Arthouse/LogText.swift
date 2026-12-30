import Foundation

/// One step the phone took. `tap` is the ID the server's lines for the same tap carry too.
struct LogLine: Codable, Equatable {
    var n: Int
    /// Milliseconds since 1970, on this phone's clock.
    var at: Double
    var tap: String?
    var step: String
    var failed: Bool
    var facts: [String: String]
}

/// The words in the phone's log. Foundation only, so `tests/run.sh` can check it.
enum LogText {
    /// The shared ID: 12 characters, made at the tap.
    static func newTapID() -> String {
        String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(12)).lowercased()
    }

    /// Same list as `clean` in functions/log.js, which cleans every line again on the server.
    private static let patterns: [(NSRegularExpression, String)] = {
        let list: [(String, String)] = [
            ("data:[\\w.+-]+/[\\w.+-]+(;[\\w=-]+)*;base64,[A-Za-z0-9+/=_-]*", "[picture]"),
            ("\\beyJ[\\w-]{5,}\\.[\\w-]+(\\.[\\w-]*)?", "[token]"),
            ("(?i)\\b(Bearer|Basic|Key)\\s+[\\w.:~+/=-]{16,}", "$1 [removed]"),
            ("\\b(sk|rk|pk|whsec)_[A-Za-z0-9_]{8,}", "[key]"),
            ("\\bcs_(test|live)_[A-Za-z0-9]{10,}", "[checkout]"),
            ("\\bAIza[\\w-]{30,}", "[key]"),
            ("(https?://[^\\s?\"'<>]+)\\?[^\\s\"'<>]*", "$1?[removed]"),
            ("[A-Za-z0-9+/_-]{120,}={0,2}", "[long data]"),
            ("[\\w.+-]{1,64}@[\\w-]{1,64}(\\.[\\w-]{1,64})+", "[email]"),
        ]
        return list.compactMap { pattern, put in
            guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
            return (regex, put)
        }
    }()

    /// Pictures, tokens, keys and emails out, and never longer than `max`.
    static func clean(_ text: String, max: Int = 300) -> String {
        var out = String(text.prefix(5_000))
        for (regex, put) in patterns {
            out = regex.stringByReplacingMatches(in: out, range: NSRange(out.startIndex..., in: out), withTemplate: put)
        }
        return out.count > max ? String(out.prefix(max)) + "…" : out
    }

    /// What an error really was: its kind, its number, its words, and the error under it.
    static func reason(_ error: Error) -> String {
        let top = error as NSError
        var out = "\(top.domain) \(top.code): \(top.localizedDescription)"
        if let under = top.userInfo[NSUnderlyingErrorKey] as? NSError {
            out += " (from \(under.domain) \(under.code))"
        }
        return clean(out)
    }

    /// Facts as short, clean text. Empty ones are left out.
    static func facts(_ facts: [String: Any?]) -> [String: String] {
        var out: [String: String] = [:]
        for (name, value) in facts {
            if let value { out[name] = clean(String(describing: value)) }
        }
        return out
    }
}
