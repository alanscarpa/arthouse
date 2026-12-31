import DeviceCheck
import SwiftUI
import UIKit
import Vision

/// The part of a picture that has to show: its middle and how wide it is, all from 0 to 1.
struct LookFocus: Decodable, Equatable {
    var x: Double
    var y: Double
    var wide: Double
}

/// What the server offers for photo looks (functions/looks.js). Names, samples and the text people
/// say yes to all come from there, so they can change without a new version of the app.
struct LookMenu: Decodable {
    struct Look: Decodable, Identifiable, Hashable {
        let id: String
        let name: String
        let line: String
        let picture: URL?
        /// Fine for a photo with kids in it. Nil while those are off.
        var kids: Bool?
    }

    /// One card at the top of the home screen: a photo, and what became of it.
    struct Card: Decodable, Identifiable {
        let look: String
        let headline: String
        let button: String
        let before: URL
        let after: URL
        /// What matters in the photo. Without it the whole photo shows, smaller.
        var beforeFocus: LookFocus?
        var id: String { after.absoluteString }
    }

    struct Words: Decodable { let hint: String }

    struct Agree: Decodable {
        let version: String
        let company: String
        let text: String
    }

    /// Something said yes to with one tap. The version goes along with the photo.
    struct Yes: Decodable {
        let version: String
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
    /// Asked once, before the first look: are they 18? Nil while the server doesn't ask.
    var adult: Yes?
    /// For photos with kids: a parent sends it, or somebody with a parent's OK. Nil while those are off.
    var guardian: Yes?
}

extension LookMenu {
    /// A sample for a look whose picture isn't on the server yet. Only debug builds bring those.
    static func sample(_ id: String) -> URL? { Bundle.main.url(forResource: "sample-look-\(id)", withExtension: "jpg") }
}

#if DEBUG
extension LookMenu {
    static let practice: LookMenu = {
        func look(_ id: String, _ name: String, _ line: String) -> Look {
            Look(id: id, name: name, line: line, picture: sample(id))
        }
        let looks = [
            look("royal", "Royal portrait", "Kneel, please"), look("monster", "Monster movie", "The city never stood a chance"), look("astronaut", "Astronaut", "All good, no gravity"),
            look("outlaw", "Outlaw", "Armed with nothing but charm"), look("anime", "Anime hero", "Same you, same room, main character"),
            look("comic", "Comic book", "Saving the day, one snack at a time"), look("fight", "Fight night", "Twelve rounds, no refunds"),
        ]
        return LookMenu(on: false, looks: looks, cards: [], left: nil, free: nil, perOrder: nil, words: Words(hint: "Try: a detective in the rain"), agree: nil)
    }()
}
#endif

/// How someone wants their photo to look: one of ours, or their own words.
enum LookChoice: Hashable {
    case ready(LookMenu.Look)
    case words(String)

    var name: String {
        switch self {
        case .ready(let look): return look.name
        case .words: return "Your idea"
        }
    }
}

/// Makes art from someone's own photo. The photo goes to our server and to the company named in the
/// menu, only after a yes to the text that says so. Nothing is sent before that.
@MainActor
final class LookStudio: ObservableObject {
    struct Made: Identifiable {
        let id: String
        let picture: Picture
        /// The name of the look, for the wall and the order.
        let name: String
        /// The ID of one of ours, or "words".
        let look: String
        fileprivate let data: Data
    }

    /// One picture being made. It goes on while they shop.
    struct Job {
        enum State {
            case making
            case done(Made)
            /// `refused`: we said no. Otherwise it broke. Neither costs a try.
            /// `asksAboutKids`: the server saw somebody who may be under 18, and nobody told it.
            case failed(String, refused: Bool, asksAboutKids: Bool)
        }

        let photo: Picture
        let choice: LookChoice
        let hasKids: Bool
        var state = State.making
    }

    /// A picture they made, with the photo it came from. Kept on this phone only.
    struct Kept: Codable, Identifiable, Equatable {
        let id: String
        let name: String
        let look: String

        private static let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("looks")
        var before: URL { Kept.folder.appendingPathComponent("\(id)-before.jpg") }
        var after: URL { Kept.folder.appendingPathComponent("\(id)-after.jpg") }
        static let list = folder.appendingPathComponent("list.json")
        static func makeRoom() { try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        static let most = 40
    }

    enum Trouble: LocalizedError {
        /// The server's friendly no. It cost no try.
        case refused(String)
        case asksAboutKids
        case noTries
        case lost

        var errorDescription: String? {
            switch self {
            case .refused(let words): return words
            case .asksAboutKids: return "Is somebody in this photo under 18?"
            case .noTries:
                #if DEBUG
                if PremiumTest.shared.isOn { return "The server counts for itself, and you’re out of tries there. It doesn’t know this phone as a test phone yet." }
                #endif
                return "You’re out of tries. A print gets you more."
            case .lost: return "The connection dropped. If it was finished, you still have your try. Give it another go."
            }
        }
    }

    private struct Asked: Decodable { let id: String; let left: Int }
    private struct State: Decodable { let status: String; let left: Int }

    @Published private(set) var menu: LookMenu?
    /// The tries they have left, as the server counts them.
    @Published private var counted: Int?
    /// The one place everything asks how many tries are left.
    var left: Int? {
        #if DEBUG
        // As after a print: more tries that don't run out. The server isn't told, and goes by its own list of
        // test accounts (functions/looks.js). Its limits on money and per day hold either way.
        if PremiumTest.shared.isOn, let counted { return counted + max(menu?.perOrder ?? 0, 10) }
        #endif
        return counted
    }
    @Published private(set) var job: Job?
    /// Newest first.
    @Published private(set) var kept: [Kept] = []
    /// The screen that shows the job is open, so nobody needs to be told it is ready.
    @Published var isWatched = false
    private var work: Task<Void, Never>?
    @AppStorage("looks.agreed") private var agreedVersion = ""
    /// The version of the question they answered with "I'm 18 or older". Their age itself is never asked.
    @AppStorage("looks.adult") private var adultVersion = ""
    /// When they said they aren't. Holds for a day, so a second tap doesn't change the answer.
    @AppStorage("looks.tooYoung") private var tooYoungAt = 0.0

    var isOn: Bool { menu?.on == true && menu?.agree != nil }

    /// What there is to pick from. Debug builds show the looks before the AI is connected, with
    /// samples; picking one then says so. Release builds show nothing until the server says it is on.
    /// Why the last look at the menu brought nothing. Shown in debug builds only.
    private(set) var whyOff = "The server hasn’t switched them on."

    var offer: LookMenu? {
        if isOn { return menu }
        #if DEBUG
        return .practice
        #else
        return nil
        #endif
    }

    /// The server doesn't ask, or they said they are 18.
    var isAdult: Bool { menu?.adult.map { $0.version == adultVersion } ?? true }
    var saidTooYoung: Bool { !isAdult && Date.now.timeIntervalSince1970 - tooYoungAt < 24 * 3600 }

    var hasAgreed: Bool { menu?.agree.map { $0.version == agreedVersion } ?? false }

    init() {
        kept = (try? Data(contentsOf: Kept.list)).flatMap { try? JSONDecoder().decode([Kept].self, from: $0) } ?? []
    }

    // MARK: One at a time

    /// `hasKids`: they told us somebody in it is under 18, and that they are the parent or have the parent's OK.
    func start(_ photo: Picture, _ choice: LookChoice, hasKids: Bool = false) {
        guard job == nil || !isMaking else { return }
        job = Job(photo: photo, choice: choice, hasKids: hasKids)
        work = Task {
            do {
                let made = try await Trace.tap("photo look") { try await make(photo, choice, hasKids) }
                guard !Task.isCancelled else { return }
                keep(made, from: photo)
                job?.state = .done(made)
            } catch is CancellationError {
            } catch {
                guard !Task.isCancelled else { return }
                PhoneLog.step("no photo look", ["error": LogText.reason(error)])
                var refused = false
                var asks = false
                if case Trouble.refused = error { refused = true }
                if case Trouble.asksAboutKids = error { asks = true }
                switch error {
                case Trouble.refused, Trouble.noTries, Trouble.asksAboutKids: break // counted where the server said so
                default:
                    PhoneLog.fail("photo look not made", error)
                }
                job?.state = .failed((error as? LocalizedError)?.errorDescription ?? "Something broke on our end.", refused: refused, asksAboutKids: asks)
            }
        }
    }

    var isMaking: Bool {
        if case .making = job?.state { return true }
        return false
    }

    /// Stops it, or forgets how it ended.
    func clear() {
        if isMaking, let job { Track.event(.lookLeft, ["kind": "cancelled", "look": lookID(job.choice)]) }
        work?.cancel()
        work = nil
        job = nil
    }

    // MARK: What they made

    private func keep(_ made: Made, from photo: Picture) {
        Kept.makeRoom()
        let one = Kept(id: made.id, name: made.name, look: made.look)
        try? made.data.write(to: one.after, options: .atomic)
        try? UIImage(cgImage: photo.shown).jpegData(compressionQuality: 0.85)?.write(to: one.before, options: .atomic)
        for old in kept.dropFirst(Kept.most - 1) { throwAway(old) }
        kept.insert(one, at: 0)
        save()
    }

    private func throwAway(_ one: Kept) {
        for file in [one.before, one.after] { try? FileManager.default.removeItem(at: file) }
        kept.removeAll { $0.id == one.id }
    }

    private func save() { try? JSONEncoder().encode(kept).write(to: Kept.list, options: .atomic) }

    func open(_ one: Kept) async throws -> (before: Picture, made: Made) {
        let (name, look, id, before, after) = (one.name, one.look, one.id, one.before, one.after)
        return try await Task.detached(priority: .userInitiated) { () throws -> (before: Picture, made: Made) in
            let data = try Data(contentsOf: after)
            var picture = try Picture(data)
            picture.look = name
            return (before: try Picture(try Data(contentsOf: before)), made: Made(id: id, picture: picture, name: name, look: look, data: data))
        }.value
    }

    // MARK: The yes

    /// Their answer to "Are you 18 or older?".
    func say(isAdult: Bool) {
        guard let adult = menu?.adult else { return }
        objectWillChange.send()
        adultVersion = isAdult ? adult.version : ""
        tooYoungAt = isAdult ? 0 : Date.now.timeIntervalSince1970
    }

    /// Whether to ask about kids before this photo goes anywhere: somebody is in it, as far as this
    /// phone can tell. Pets and places aren't asked about. When it can't tell, we ask.
    func shouldAskAboutKids(_ photo: Picture) async -> Bool {
        guard menu?.guardian != nil else { return false }
        let image = photo.shown
        return await Task.detached(priority: .userInitiated) { () -> Bool in
            let faces = VNDetectFaceRectanglesRequest()
            let people = VNDetectHumanRectanglesRequest()
            people.upperBodyOnly = true
            do {
                try VNImageRequestHandler(cgImage: image).perform([faces, people])
            } catch { return true }
            return !(faces.results ?? []).isEmpty || !(people.results ?? []).isEmpty
        }.value
    }

    func agree() {
        guard let agree = menu?.agree else { return }
        objectWillChange.send()
        agreedVersion = agree.version
        PhoneLog.step("said yes to photo looks", ["version": agree.version])
    }

    /// Settings: takes the yes back. The next photo asks again.
    func takeBackYes() {
        objectWillChange.send()
        agreedVersion = ""
    }

    /// Quiet: without an answer the cards and the button just aren't there.
    func load() async {
        guard Backend.isReady else { return }
        do {
            let new = try JSONDecoder().decode(LookMenu.self, from: try await Backend.call("GET", "v1/looks", function: "looks"))
            menu = new
            counted = new.left
            whyOff = "The server hasn’t switched them on."
        } catch {
            whyOff = "\((error as? LocalizedError)?.errorDescription ?? "No answer.") \(LogText.reason(error))"
            PhoneLog.step("photo looks stay hidden", ["error": LogText.reason(error)])
        }
    }

    /// Takes half a minute or so. The picture that comes back is the one that gets printed.
    private func make(_ photo: Picture, _ choice: LookChoice, _ hasKids: Bool) async throws -> Made {
        guard isAdult, hasAgreed, let agree = menu?.agree else { throw Trouble.refused("Say yes to how your photo is used first.") }
        // `shown` was drawn anew from the photo, so the location and the rest stayed behind.
        let image = photo.shown
        guard let jpeg = await Task.detached(priority: .userInitiated, operation: { UIImage(cgImage: image).jpegData(compressionQuality: 0.9) }).value else {
            throw Picture.Failure.unreadable
        }
        // Keeps going for a while if someone looks at another app.
        let time = BackgroundTime("photo look")
        defer { time.end() }

        let device = await Self.deviceToken()
        var want: [String: Any] = ["agreed": agree.version]
        if let adult = menu?.adult { want["adult"] = adult.version }
        if hasKids, let guardian = menu?.guardian { want["guardian"] = guardian.version }
        switch choice {
        case .ready(let look): want["look"] = look.id
        case .words(let words): want["words"] = words
        }
        if let device { want["device"] = device }
        Track.event(.lookAsked, ["look": lookID(choice)])
        do {
            let asked = try JSONDecoder().decode(Asked.self, from: try await Backend.call("POST", "v1/looks", function: "looks", json: want, timeout: 60))
            let state = try await send(jpeg, to: asked.id, device: device)
            counted = state.left
            let bytes = try await Backend.call("GET", "v1/looks/\(asked.id)/picture", function: "looks", timeout: 60)
            let name = choice.name
            let picture = try await Task.detached(priority: .userInitiated) { () throws -> Picture in
                var made = try Picture(bytes)
                made.look = name
                return made
            }.value
            Track.win("look", ["look": lookID(choice)])
            return Made(id: asked.id, picture: picture, name: name, look: lookID(choice), data: bytes)
        } catch Backend.Failure.said(_, _, let reason) where reason == "refused-kidsAsk" {
            throw Trouble.asksAboutKids // a question back, not a no
        } catch Backend.Failure.said(let status, let words, _) where status == 422 {
            Track.event(.lookRefused, ["kind": "rules", "look": lookID(choice)])
            throw Trouble.refused(words)
        } catch Backend.Failure.said(let status, _, _) where status == 402 {
            counted = 0
            Track.event(.lookRefused, ["kind": "tries", "look": lookID(choice)])
            throw Trouble.noTries
        } catch Backend.Failure.said(let status, _, let reason) where status == 428 {
            Track.event(.lookLeft, ["kind": "new-terms", "look": lookID(choice)])
            // One of the texts changed since: ask that one again.
            switch reason {
            case "adult": adultVersion = ""
            case "guardian": break
            default: agreedVersion = ""
            }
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

    /// Takes it off this phone, and off our server now instead of tomorrow.
    func delete(_ made: Made) async {
        if let one = kept.first(where: { $0.id == made.id }) {
            throwAway(one)
            save()
        }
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

/// Some time to finish after the app is put away. When it runs out iOS only pauses the app, and `send`
/// asks the server what became of the picture.
@MainActor
private final class BackgroundTime {
    private var id = UIBackgroundTaskIdentifier.invalid

    init(_ name: String) {
        id = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            MainActor.assumeIsolated { self?.end() }
        }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
