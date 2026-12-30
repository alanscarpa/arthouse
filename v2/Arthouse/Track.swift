import FirebaseAnalytics
import Foundation

/// Counts what people do, so we see what works and where they stop. Goes to Google Analytics without
/// a name or an account, only the random number Google gives this install. No advertising ID.
/// What is counted: `TrackEvent`. What may go with it: `TrackFacts`.
enum Track {
    static func event(_ event: TrackEvent, _ facts: [String: Any] = [:]) {
        guard Backend.isReady else { return }
        Analytics.logEvent(event.rawValue, parameters: TrackFacts.clean(facts))
    }

    /// Once, after Firebase is set up. Test builds are marked, so they can be left out of the numbers.
    static func start() {
        guard Backend.isReady else { return }
        #if DEBUG
        Analytics.setUserProperty("test", forName: "build")
        #else
        Analytics.setUserProperty("store", forName: "build")
        #endif
    }

    /// Something they wanted didn't happen. `step` is our own name for it, never something typed.
    static func problem(_ step: String, _ error: Error?) {
        if error is CancellationError { return }
        var offline = (error as? URLError)?.code == .notConnectedToInternet
        if let failure = error as? Backend.Failure, case .offline = failure { offline = true }
        event(.problem, ["step": TrackFacts.code(step), "offline": offline])
    }
}

extension Hanging {
    /// What hangs here, for the counts: art, a set, their own photo, or a photo made into art.
    var what: String {
        if isSet { return "set" }
        guard let subject = subjects.first else { return "other" }
        if subject.art != nil { return "art" }
        return subject.look == nil ? "photo" : "look"
    }

    var trackFacts: [String: Any] {
        ["what": what, "kind": product.kind.id, "size": product.size.id, "count": subjects.count]
    }
}
