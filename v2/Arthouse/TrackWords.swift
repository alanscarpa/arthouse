import Foundation

/// Everything the app counts, in the order people go through it (README, "What we count"). Foundation
/// only, so `tests/run.sh` can check it.
enum TrackEvent: String, CaseIterable {
    // Looking around
    case pickDone = "pick_done"
    case pickSkipped = "pick_skipped"
    case tabOpened = "tab_opened"
    case searched = "searched"
    case artOpened = "art_opened"
    case setOpened = "set_opened"
    case zoomed = "art_zoomed"
    case saved = "art_saved"
    case notMyStyle = "art_not_my_style"
    case deckAnswer = "deck_answer"
    case deckDone = "deck_done"
    case shared = "picture_shared"
    // Their own wall
    case cameraOpened = "camera_opened"
    case cameraTrouble = "camera_trouble"
    case wallMissed = "wall_missed"
    case hung = "picture_hung"
    case roomMatched = "room_matched"
    // Their own photo, and the looks
    case lookCardTapped = "look_card_tapped"
    case photoPicked = "photo_picked"
    case looksShown = "looks_shown"
    case lookSkipped = "look_skipped"
    case lookYesAsked = "look_yes_asked"
    case lookYes = "look_yes"
    case lookAsked = "look_asked"
    case lookMade = "look_made"
    case lookRefused = "look_refused"
    case lookFailed = "look_failed"
    case lookCancelled = "look_cancelled"
    case lookTriesOut = "look_tries_out"
    // Buying
    case getTapped = "get_tapped"
    case sizesOpened = "sizes_opened"
    case sizePicked = "size_picked"
    case buyTapped = "buy_tapped"
    case checkoutOpened = "checkout_opened"
    case checkoutLeft = "checkout_left"
    case checkoutExpired = "checkout_expired"
    case ordered = "print_ordered"
    // What went wrong. The details are in Crashlytics under the same step.
    case problem = "problem"
}

/// What may go with an event. Anything else is dropped here, in one place, so a photo, a name, an
/// address or something typed can't slip along: only known facts, and only numbers, yes or no, and
/// short codes like "12x16".
enum TrackFacts {
    static let names: Set<String> = ["from", "tab", "genre", "found", "yep", "yeps", "way", "look", "what", "kind", "size", "count", "dollars", "test", "seconds", "step", "offline"]

    static func clean(_ facts: [String: Any]) -> [String: Any] {
        var out: [String: Any] = [:]
        for (name, value) in facts where names.contains(name) {
            switch value {
            case let yes as Bool: out[name] = yes ? 1 : 0
            case let number as Int: out[name] = min(max(number, 0), 100_000)
            case let text as String: out[name] = isCode(text) ? text : "other"
            default: break
            }
        }
        return out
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
}
