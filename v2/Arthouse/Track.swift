import FirebaseAnalytics
import FirebaseCrashlytics
import Foundation
import os
import SwiftUI

/// Counts what people do, so we see what works and where they stop. Goes to Google Analytics without
/// a name or an account, only the random number Google gives this install. No advertising ID.
/// The standard is the same in every app (neural-currents, skills/app-logging/events.md).
/// What is counted: `TrackEvent`. What may go with it: `TrackFacts`.
enum Track {
    /// The app did what it's for: art hung on their own wall ("wall"), or their photo made into art ("look").
    static func win(_ kind: String, _ facts: [String: Any] = [:]) {
        let all = facts.merging(["kind": kind]) { _, new in new }
        once(.firstWin, all)
        event(.win, all)
    }

    /// Something they wanted didn't happen. `action` is our own name for it, never something typed.
    static func failed(_ action: String, _ error: Error?) {
        if error is CancellationError { return }
        var code = "none"
        if let failure = error as? Backend.Failure {
            switch failure {
            case .offline: code = "offline"
            case .notReady: code = "not-ready"
            case .said(let status, _, _): code = "server \(status)"
            }
        } else if let error {
            let known = error as NSError
            code = "\(known.domain) \(known.code)"
        }
        event(.actionFailed, ["action": TrackFacts.code(action), "code": code])
    }

    static func event(_ event: TrackEvent, _ facts: [String: Any] = [:]) {
        send(event.rawValue, TrackFacts.clean(facts))
    }

    /// Once per install.
    static func once(_ event: TrackEvent, _ facts: [String: Any] = [:]) {
        let key = "track.once.\(event.rawValue)"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        self.event(event, facts)
    }

    static func screen(_ screen: TrackScreen) {
        send(AnalyticsEventScreenView, [AnalyticsParameterScreenName: screen.rawValue])
    }

    private static let console = Logger(subsystem: "com.thescarpagroup.ArtHouse", category: "track")

    private static func send(_ name: String, _ facts: [String: Any]) {
        #if DEBUG
        console.log("\(name, privacy: .public) \(String(describing: facts), privacy: .public)")
        #endif
        guard counts else { return }
        Analytics.logEvent(name, parameters: facts)
    }

    // MARK: On and off

    private static let offKey = "reports.off"

    /// Their switch in Settings. On until they turn it off. Covers crash reports too.
    static var isAllowed: Bool {
        get { !UserDefaults.standard.bool(forKey: offKey) }
        set {
            UserDefaults.standard.set(!newValue, forKey: offKey)
            apply()
        }
    }

    /// Once, after Firebase is set up. Info.plist starts the counting off, so nothing goes out before
    /// their switch has been read.
    static func start() { apply() }

    private static func apply() {
        guard Backend.isReady else { return }
        Crashlytics.crashlytics().setCrashlyticsCollectionEnabled(isAllowed) // counts from the next launch on
        if !isAllowed { Crashlytics.crashlytics().deleteUnsentReports() }
        Analytics.setAnalyticsCollectionEnabled(counts)
        if counts { Analytics.setUserProperty(build, forName: "build") }
    }

    /// Debug builds print what they would count, and count nothing unless started with -FIRDebugEnabled.
    private static var counts: Bool {
        guard Backend.isReady, isAllowed else { return false }
        #if DEBUG
        return ProcessInfo.processInfo.arguments.contains("-FIRDebugEnabled")
        #else
        return true
        #endif
    }

    /// Tells customers from our own test builds.
    private static var build: String {
        #if DEBUG
        return "debug"
        #else
        return Bundle.main.appStoreReceiptURL?.lastPathComponent == "sandboxReceipt" ? "testflight" : "store"
        #endif
    }
}

extension View {
    /// Counts the screen each time it shows.
    func trackScreen(_ screen: TrackScreen) -> some View {
        onAppear { Track.screen(screen) }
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
        ["what": what, "kind": product.kind.id, "size": product.size.id]
    }
}
