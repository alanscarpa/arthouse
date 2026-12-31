import Foundation

/// Everything the app counts (README, "What we count"). The first part has the same names and meanings
/// in every app Alan owns, so they can stand side by side. Foundation only, so `tests/run.sh` can check it.
enum TrackEvent: String, CaseIterable {
    // Shared by every app. Never renamed.
    case setupDone = "setup_done"
    case firstWin = "first_win"
    case win = "win"
    case share = "share"
    case permissionAnswered = "permission_answered"
    case paywallSeen = "paywall_seen"
    case beginCheckout = "begin_checkout"
    case purchase = "purchase"
    case actionFailed = "action_failed"

    // This app's own.
    case artOpened = "art_opened"
    case artSaved = "art_saved"
    case searched = "art_searched"
    case genresOpened = "genres_opened"
    case genrePicked = "genre_picked"
    case deckAnswered = "deck_answered"
    case deckDone = "deck_done"
    case wallMissed = "wall_missed"
    case photoPicked = "photo_picked"
    case lookCardOpened = "look_card_opened"
    case lookAsked = "look_asked"
    case lookRefused = "look_refused"
    case lookLeft = "look_left"
    case sizePicked = "size_picked"
    case checkoutLeft = "checkout_left"
    case supportOpened = "support_opened"
    case supportSent = "support_sent"
}

/// The screens, by the names they have in the counts.
enum TrackScreen: String, CaseIterable {
    case first, shop, deck, saved, photo, wall, camera, zoom, looks, orders, settings, support
}

/// What may go with an event. Anything else is dropped here, in one place, so a photo, a name, an
/// address or something typed can't slip along: only known facts, and only numbers, yes or no, and
/// short codes like "12x16".
enum TrackFacts {
    /// `kind` to `currency` are shared by every app; the last three are ours.
    static let names: Set<String> = ["kind", "place", "method", "action", "code", "permission", "answer", "size", "count", "value", "currency", "genre", "look", "what"]

    static func clean(_ facts: [String: Any]) -> [String: Any] {
        var out: [String: Any] = [:]
        for (name, value) in facts where names.contains(name) {
            switch value {
            case let yes as Bool: out[name] = yes ? "yes" : "no"
            case let number as Int: out[name] = band(number)
            case let money as Double where name == "value": out[name] = money
            case let text as String: out[name] = isFine(text, for: name) ? text : "other"
            default: break
            }
        }
        return out
    }

    private static func isFine(_ text: String, for name: String) -> Bool {
        switch name {
        // An error's family and number, like "NSURLErrorDomain -1001". Never its words.
        case "code": return text.range(of: "^[A-Za-z0-9_.-]{1,80}( -?[0-9]{1,9})?$", options: .regularExpression) != nil
        case "currency": return text.range(of: "^[A-Z]{3}$", options: .regularExpression) != nil
        default: return isCode(text)
        }
    }

    /// Lower case letters, digits and dashes, up to 40.
    static func isCode(_ text: String) -> Bool {
        text.range(of: "^[a-z0-9][a-z0-9-]{0,39}$", options: .regularExpression) != nil
    }

    /// The name of a step in our own code, as a code: "payment page not opened" is "payment-page-not-opened".
    static func code(_ step: String) -> String {
        let parts = step.lowercased().split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }
        return String(parts.joined(separator: "-").prefix(40))
    }

    /// Amounts in bands, so nobody can be told apart by an exact number.
    static func band(_ number: Int) -> String {
        switch number {
        case ...0: return "0"
        case 1: return "1"
        case ...5: return "2 to 5"
        case ...20: return "6 to 20"
        case ...100: return "21 to 100"
        default: return "over 100"
        }
    }
}
