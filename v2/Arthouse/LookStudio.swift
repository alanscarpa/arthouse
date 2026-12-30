import DeviceCheck
import SwiftUI
import UIKit

/// What the server offers for photo looks (functions/looks.js). Names, samples and the text people
/// say yes to all come from there, so they can change without a new version of the app.
struct LookMenu: Decodable {
    struct Look: Decodable, Identifiable, Hashable {
        let id: String
        let name: String
        let line: String
        let picture: URL?
    }

    /// One card at the top of the home screen: a photo, and what became of it.
    struct Card: Decodable, Identifiable {
        let look: String
        let headline: String
        let button: String
        let before: URL
        let after: URL
        var id: String { after.absoluteString }
    }

    struct Words: Decodable { let hint: String }

    struct Agree: Decodable {
        let version: String
        let company: String
        let text: String
    }

    let on: Bool
    let looks: [Look]
    let cards: [Card]
    let left: Int?
    let free: Int?
    let perOrder: Int?
    let words: Words?
    let agree: Agree?
}

/// How someone wants their photo to look: one of ours, or their own words.
enum LookChoice: Hashable {
    case ready(LookMenu.Look)
    case words(String)

    var name: String {
        switch self {
        case .ready(let look): return look.name
        case .words: return "Your own look"
        }
    }
}

/// Makes art from someone's own photo. The photo goes to our server and to the company named in the
/// menu, only after a yes to the text that says so. Nothing is sent before that.
@MainActor
final class LookStudio: ObservableObject {
    struct Made {
        let id: String
        let picture: Picture
        let choice: LookChoice
    }

    enum Trouble: LocalizedError {
        /// The server's friendly no. It cost no try.
        case refused(String)
        case noTries
        case lost

        var errorDescription: String? {
            switch self {
            case .refused(let words): return words
            case .noTries: return "You’re out of tries. A print gets you more."
            case .lost: return "The connection dropped. If it was finished, you still have your try. Give it another go."
            }
        }
    }

    private struct Asked: Decodable { let id: String; let left: Int }
    private struct State: Decodable { let status: String; let left: Int }

    @Published private(set) var menu: LookMenu?
    @Published private(set) var left: Int?
    @AppStorage("looks.agreed") private var agreedVersion = ""

    var isOn: Bool { menu?.on == true && menu?.agree != nil }
    var hasAgreed: Bool { menu?.agree.map { $0.version == agreedVersion } ?? false }

    func agree() {
        guard let agree = menu?.agree else { return }
        agreedVersion = agree.version
        PhoneLog.step("said yes to photo looks", ["version": agree.version])
    }

    /// Settings: takes the yes back. The next photo asks again.
    func takeBackYes() { agreedVersion = "" }

    /// Quiet: without an answer the cards and the button just aren't there.
    func load() async {
        guard Backend.isReady else { return }
        do {
            let new = try JSONDecoder().decode(LookMenu.self, from: try await Backend.call("GET", "v1/looks", function: "looks"))
            menu = new
            left = new.left
        } catch {
            PhoneLog.step("photo looks stay hidden", ["error": LogText.reason(error)])
        }
    }

    /// Takes half a minute or so. The picture that comes back is the one that gets printed.
    func make(_ photo: Picture, _ choice: LookChoice) async throws -> Made {
        guard hasAgreed, let agree = menu?.agree else { throw Trouble.refused("Say yes to how your photo is used first.") }
        // `shown` was drawn anew from the photo, so the location and the rest stayed behind.
        let image = photo.shown
        guard let jpeg = await Task.detached(priority: .userInitiated, operation: { UIImage(cgImage: image).jpegData(compressionQuality: 0.9) }).value else {
            throw Picture.Failure.unreadable
        }
        // Keeps going for a while if someone looks at another app.
        let time = UIApplication.shared.beginBackgroundTask(withName: "photo look")
        defer { UIApplication.shared.endBackgroundTask(time) }

        let device = await Self.deviceToken()
        var want: [String: Any] = ["agreed": agree.version]
        switch choice {
        case .ready(let look): want["look"] = look.id
        case .words(let words): want["words"] = words
        }
        if let device { want["device"] = device }
        Track.event(.lookAsked, ["look": lookID(choice)])
        do {
            let asked = try JSONDecoder().decode(Asked.self, from: try await Backend.call("POST", "v1/looks", function: "looks", json: want, timeout: 60))
            let state = try await send(jpeg, to: asked.id, device: device)
            left = state.left
            let bytes = try await Backend.call("GET", "v1/looks/\(asked.id)/picture", function: "looks", timeout: 60)
            let name = choice.name
            let picture = try await Task.detached(priority: .userInitiated) { () throws -> Picture in
                var made = try Picture(bytes)
                made.look = name
                return made
            }.value
            Track.event(.lookMade, ["look": lookID(choice)])
            return Made(id: asked.id, picture: picture, choice: choice)
        } catch Backend.Failure.said(let status, let words) where status == 422 {
            Track.event(.lookRefused, ["look": lookID(choice)])
            throw Trouble.refused(words)
        } catch Backend.Failure.said(let status, _) where status == 402 {
            left = 0
            Track.event(.lookTriesOut)
            throw Trouble.noTries
        } catch Backend.Failure.said(let status, _) where status == 428 {
            agreedVersion = "" // the text changed since: ask again
            await load()
            throw Trouble.refused("We changed how we explain this. Have another look and say yes again.")
        }
    }

    /// Sends the photo and waits. If the connection drops meanwhile, asks what became of it.
    private func send(_ jpeg: Data, to id: String, device: String?) async throws -> State {
        do {
            return try JSONDecoder().decode(State.self, from: try await Backend.call(
                "PUT", "v1/looks/\(id)/photo", function: "looks", jpeg: jpeg, extra: device.map { ["X-Arthouse-Device": $0] } ?? [:], timeout: 240))
        } catch Backend.Failure.offline {
            for _ in 0..<20 {
                try await Task.sleep(for: .seconds(5))
                guard let data = try? await Backend.call("GET", "v1/looks/\(id)", function: "looks"),
                      let state = try? JSONDecoder().decode(State.self, from: data) else { continue }
                if state.status == "done" { return state }
                if state.status != "making" { break }
            }
            throw Trouble.lost
        }
    }

    func report(_ made: Made, why: String) async {
        do {
            _ = try await Backend.call("POST", "v1/looks/\(made.id)/report", function: "looks", json: ["why": why])
        } catch { PhoneLog.fail("report not sent", error) }
    }

    /// Takes it off our server now, instead of tomorrow.
    func delete(_ made: Made) async {
        do {
            _ = try await Backend.call("DELETE", "v1/looks/\(made.id)", function: "looks")
        } catch { PhoneLog.trouble("picture not deleted, the server does it within a day", error) }
    }

    private func lookID(_ choice: LookChoice) -> String {
        if case .ready(let look) = choice { return look.id }
        return "words" // never what they typed
    }

    /// Apple's anonymous proof that this is one iPhone, so a fresh install doesn't bring new free tries.
    private static func deviceToken() async -> String? {
        guard DCDevice.current.isSupported else { return nil }
        do {
            return try await DCDevice.current.generateToken().base64EncodedString()
        } catch {
            PhoneLog.trouble("no device token", error)
            return nil
        }
    }
}
