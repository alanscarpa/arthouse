import DeviceCheck
import FirebaseAnalytics
import FirebaseAppCheck
import FirebaseAuth
import FirebaseCore
import Foundation

/// Arthouse's server on Firebase (functions/). Used for the art list and for orders: previews of
/// someone's own photos work without it, and without a network. Every call proves two things: which guest it is, and that it is the real app.
enum Backend {
    static let tapHeader = "X-Arthouse-Tap"
    static let appHeader = "X-Arthouse-App"

    private(set) static var isReady = false
    private(set) static var base = ""
    static var url: String { "\(base)/api" }

    static func configure() {
        guard !isReady, Bundle.main.path(forResource: "GoogleService-Info", ofType: "plist") != nil else { return }
        #if DEBUG || targetEnvironment(simulator)
        AppCheck.setAppCheckProviderFactory(AppCheckDebugProviderFactory())
        #else
        AppCheck.setAppCheckProviderFactory(AttestFactory())
        #endif
        FirebaseApp.configure()
        guard let project = FirebaseApp.app()?.options.projectID else { return }
        base = "https://us-central1-\(project).cloudfunctions.net"
        isReady = true
    }

    static var appVersion: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "" }

    enum Failure: LocalizedError {
        case notReady
        case offline
        /// The server's own plain words.
        case said(Int, String)

        var errorDescription: String? {
            switch self {
            case .notReady: return "Ordering isn’t available in this version."
            case .offline: return "No connection. Check your internet and try again."
            case .said(_, let words): return words
            }
        }
    }

    /// `quiet` for the phone's own log: a line about a failed line would never end.
    static func headers(quiet: Bool = false) async throws -> [String: String] {
        guard isReady else { return [:] }
        let user: User
        if let current = Auth.auth().currentUser {
            user = current
        } else {
            user = try await Auth.auth().signInAnonymously().user
            PhoneLog.step("guest account made")
        }
        var headers = ["Authorization": "Bearer \(try await user.getIDToken())"]
        do {
            headers["X-Firebase-AppCheck"] = try await AppCheck.appCheck().token(forcingRefresh: false).token
        } catch {
            if !quiet { PhoneLog.trouble("no App Check token", error) } // the server decides if it's needed
        }
        return headers
    }

    /// One call to the server. Logs what was asked, what came back and how long it took.
    /// `function` is which of the server's functions it goes to: the shop, or the one for photo looks.
    static func call(_ method: String, _ path: String, function: String = "api", json: [String: Any]? = nil, jpeg: Data? = nil,
                     extra: [String: String] = [:], timeout: TimeInterval = 20) async throws -> Data {
        guard isReady, let address = URL(string: "\(base)/\(function)/\(path)") else { throw Failure.notReady }
        let tap = Trace.current ?? LogText.newTapID()
        // An order's number stays out of the step's name, so the same step can be counted.
        let what = "\(method) \(path.split(separator: "/").filter { $0.count != 10 || $0.uppercased() != $0 }.joined(separator: "/"))"
        var request = URLRequest(url: address)
        request.httpMethod = method
        request.timeoutInterval = timeout
        let began = Date()
        func ms() -> Int { Int(Date().timeIntervalSince(began) * 1000) }
        do {
            for (name, value) in try await headers() { request.setValue(value, forHTTPHeaderField: name) }
            for (name, value) in extra { request.setValue(value, forHTTPHeaderField: name) }
            request.setValue(tap, forHTTPHeaderField: tapHeader)
            request.setValue(PhoneLog.app, forHTTPHeaderField: appHeader)
            if let json {
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.httpBody = try JSONSerialization.data(withJSONObject: json)
            } else if let jpeg {
                request.setValue("image/jpeg", forHTTPHeaderField: "Content-Type")
                request.httpBody = jpeg
            }
            PhoneLog.step("\(what): asked", ["sentKB": (request.httpBody?.count ?? 0) / 1024], tap: tap)
            let (data, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(status) else {
                let answer = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
                let words = answer?["error"] as? String
                PhoneLog.trouble("\(what): refused", nil, ["status": status, "ms": ms(), "said": words, "reason": answer?["reason"] as? String], tap: tap)
                throw Failure.said(status, words ?? "Something went wrong. Try again in a minute.")
            }
            PhoneLog.step("\(what): answered", ["status": status, "ms": ms()], tap: tap)
            return data
        } catch let error as Failure {
            throw error
        } catch let error as CancellationError {
            throw error
        } catch {
            if (error as? URLError)?.code == .cancelled { throw CancellationError() }
            PhoneLog.trouble("\(what): no answer", error, ["ms": ms()], tap: tap)
            throw Failure.offline
        }
    }
}

private final class AttestFactory: NSObject, AppCheckProviderFactory {
    func createProvider(with app: FirebaseApp) -> AppCheckProvider? {
        AppAttestProvider(app: app)
    }
}

/// The few things worth counting. No photos, names or order numbers.
enum Track {
    enum Event: String {
        case photoPicked = "photo_picked"
        case artOpened = "art_opened"
        case searched = "searched"
        case hung = "picture_hung"
        case shared = "picture_shared"
        case sizesOpened = "sizes_opened"
        case deckDone = "deck_done"
        case checkoutOpened = "checkout_opened"
        case ordered = "print_ordered"
        case lookCardTapped = "look_card_tapped"
        case lookAsked = "look_asked"
        case lookMade = "look_made"
        case lookRefused = "look_refused"
        case lookTriesOut = "look_tries_out"
    }

    static func event(_ event: Event, _ facts: [String: Any] = [:]) {
        guard Backend.isReady else { return }
        Analytics.logEvent(event.rawValue, parameters: facts)
    }
}
