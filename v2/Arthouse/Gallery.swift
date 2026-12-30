import CoreGraphics
import ImageIO
import SwiftUI

/// The art to look at, and what this person likes. Kept on the phone, so the app opens with
/// something on the screen even without a connection.
@MainActor
final class Gallery: ObservableObject {
    @Published private(set) var engine = ArtEngine([])
    /// The server's rows, the top one first.
    @Published private(set) var rows: [ArtRow] = []
    @Published private(set) var taste = Taste()
    @Published private(set) var saved: [String] = []
    @Published private(set) var room: Room
    @Published private(set) var deck = Deck(day: 0, cards: [])
    private(set) var search = ArtSearch(ArtEngine([]))
    /// The day whose deck was counted as done, so undoing the last card doesn't count it twice.
    private var counted = 0
    /// What was before each answer in the deck, for Undo.
    private var before: [(taste: Taste, saved: [String], deck: Deck)] = []
    /// What the server hasn't heard yet, for "Top sellers" and "Most hung".
    private var liked: [String: Set<String>] = [:]

    /// The pictures of the day, to say yep or nope to.
    struct Deck: Codable {
        static let size = 10
        let day: Int
        var cards: [String]
        var at = 0
        var yeps: [String] = []
        var isOver: Bool { at >= cards.count }
    }

    private static let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    private static func file(_ name: String) -> URL { folder.appendingPathComponent(name) }
    private static let savedKey = "saved.art"
    private static let startedKey = "picked.three"

    private static func read<T: Decodable>(_ name: String) -> T? {
        (try? Data(contentsOf: file(name))).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }

    private static func write<T: Encodable>(_ value: T, _ name: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        try? data.write(to: file(name), options: .atomic)
    }

    init() {
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        started = UserDefaults.standard.bool(forKey: Self.startedKey)
        room = Self.read("room.json") ?? .dorm
        taste = Self.read("taste-2.json") ?? Taste()
        saved = UserDefaults.standard.stringArray(forKey: Self.savedKey) ?? []
        deck = Self.read("deck.json") ?? Deck(day: 0, cards: [])
        let list: ArtList = Self.read("art-2.json") ?? .starter
        use(list)
    }

    private func use(_ list: ArtList) {
        engine = ArtEngine(list.art)
        search = ArtSearch(engine)
        rows = list.rows
        dealToday()
    }

    func load() async {
        guard Backend.isReady else { return }
        do {
            let list = try JSONDecoder().decode(ArtList.self, from: try await Backend.call("GET", "v1/art"))
            // Until the server has art of its own, the app keeps what it came with.
            guard list.art.count >= PickThree.slots else { return }
            Self.write(list, "art-2.json")
            use(list)
        } catch {
            PhoneLog.step("art list not loaded", ["error": LogText.reason(error), "kept": engine.art.count])
        }
    }

    var art: [ArtPiece] { engine.art }
    func piece(_ id: String) -> ArtPiece? { engine.by[id] }
    func pieces(_ ids: [String]) -> [ArtPiece] { ids.compactMap(piece) }
    var savedPieces: [ArtPiece] { pieces(saved) }

    // MARK: The shop, in rows

    /// The server's top row first ("Our picks", then "Most hung", then "Top sellers"), this person's
    /// own rows under it, and then the rest of the server's.
    var browse: [ArtRow] {
        func ids(_ pieces: [ArtPiece]) -> [String] { pieces.prefix(10).map(\.id) }
        func open(_ pieces: [ArtPiece]) -> [ArtPiece] { pieces.filter { !engine.blocked(taste, $0) } }
        var mine: [ArtRow] = []
        if let last = taste.likes.lazy.compactMap({ self.piece($0) }).first {
            mine.append(ArtRow(id: "because", title: "Because \(last.spoken)", why: nil, pieces: ids(open(engine.moreLike(last)))))
        }
        if taste.knowsEnough { mine.insert(ArtRow(id: "for-you", title: "For you", why: nil, pieces: ids(engine.forYou(taste, most: 10))), at: 0) }
        // Once it knows the real room, that comes first of theirs.
        mine.insert(ArtRow(id: "room", title: room.row, why: nil, pieces: ids(open(engine.match(room.palette)))), at: room.kind == .own ? 0 : mine.count)
        let rest = rows.dropFirst().map { row in
            row.sets != nil ? row : ArtRow(id: row.id, title: row.title, why: row.why, pieces: open(pieces(row.pieces)).map(\.id))
        }
        let wild = ArtRow(id: "wild", title: "Wild cards", why: "Nothing like what you picked", pieces: Array(engine.wild(taste).prefix(6).map(\.id)))
        return (Array(rows.prefix(1)) + mine + rest + [wild]).filter { $0.sets != nil || $0.pieces.count >= ArtRow.least }
    }

    /// The one picture shown big on the wall: their taste, and right for the room.
    var hero: ArtPiece? {
        let palette = room.palette
        return ArtEngine.sorted(art.filter { !$0.landscape && !engine.blocked(taste, $0) }) { engine.score(taste, $0) + 6 * engine.fit(palette, $0) }.first
    }

    // MARK: Learning

    func note(_ act: Taste.Act, _ piece: ArtPiece) {
        engine.learn(&taste, act, piece.id)
        switch act {
        case .opened, .hung, .saved: liked[act.rawValue, default: []].insert(piece.id)
        default: break
        }
        Self.write(taste, "taste-2.json")
    }

    func isSaved(_ piece: ArtPiece) -> Bool { saved.contains(piece.id) }

    func toggleSaved(_ piece: ArtPiece) {
        if let at = saved.firstIndex(of: piece.id) {
            saved.remove(at: at)
        } else {
            saved.insert(piece.id, at: 0)
            note(.saved, piece)
            Track.event(.artSaved, ["genre": piece.genres.first ?? "none"])
        }
        UserDefaults.standard.set(saved, forKey: Self.savedKey)
    }

    func notMyStyle(_ piece: ArtPiece) {
        if saved.contains(piece.id) { toggleSaved(piece) }
        note(.notMyStyle, piece)
    }

    func forgetTaste() {
        taste = Taste()
        liked = [:]
        before = []
        deck = Deck(day: 0, cards: [])
        for name in ["taste-2.json", "deck.json"] { try? FileManager.default.removeItem(at: Self.file(name)) }
        dealToday()
    }

    /// When the app is put away: which pieces were liked. Not who liked them.
    func tellServer() async {
        let body = liked.mapValues { Array($0.prefix(100)) }
        guard Backend.isReady, !body.isEmpty else { return }
        liked = [:]
        _ = try? await Backend.call("POST", "v1/liked", json: body)
    }

    // MARK: The first open

    /// False until they tapped three, or skipped.
    @Published private(set) var started: Bool

    /// Opens the shop on what they tapped. The taps land in Saved. Skipping teaches it nothing.
    func start(_ pick: PickThree?) {
        if let pick {
            taste = pick.taste
            saved = Array(pick.picked.reversed()) + saved.filter { !pick.picked.contains($0) }
            liked[Taste.Act.saved.rawValue, default: []].formUnion(pick.picked)
            UserDefaults.standard.set(saved, forKey: Self.savedKey)
            Self.write(taste, "taste-2.json")
        }
        started = true
        UserDefaults.standard.set(true, forKey: Self.startedKey)
        deal()
    }

    // MARK: Yep or nope

    static var today: Int { Int((Date().timeIntervalSince1970 + Double(TimeZone.current.secondsFromGMT())) / 86_400) }

    private func dealToday() {
        guard !art.isEmpty, deck.day != Self.today || deck.cards.contains(where: { piece($0) == nil }) else { return }
        deal()
    }

    func deal() {
        deck = Deck(day: Self.today, cards: engine.deck(taste, not: saved, Deck.size).map(\.id))
        before = []
        Self.write(deck, "deck.json")
    }

    func refreshDay() { dealToday() }

    /// A yep is saved. A nope only takes this one out of "For you".
    func answer(_ yep: Bool) {
        guard !deck.isOver, let piece = self.piece(deck.cards[deck.at]) else { return }
        before.append((taste, saved, deck))
        taste.judged[piece.id] = (taste.judged.values.max() ?? 0) + 1
        if yep, !isSaved(piece) { toggleSaved(piece) } else { note(yep ? .saved : .nah, piece) }
        Track.event(.deckAnswered, ["answer": yep, "genre": piece.genres.first ?? "none"])
        deck.at += 1
        if yep { deck.yeps.append(piece.id) }
        Self.write(deck, "deck.json")
        if deck.isOver, counted != deck.day {
            counted = deck.day
            Track.event(.deckDone, ["count": deck.yeps.count])
        }
    }

    var canUndo: Bool { !before.isEmpty }

    func undo() {
        guard let last = before.popLast() else { return }
        (taste, saved, deck) = last
        Self.write(taste, "taste-2.json")
        Self.write(deck, "deck.json")
        UserDefaults.standard.set(saved, forKey: Self.savedKey)
    }

    /// Three to hang as a set: today's yeps, then what they liked before.
    var topThree: [ArtPiece] {
        var ids: [String] = []
        for id in Array(deck.yeps.reversed()) + saved + taste.likes where !ids.contains(id) { ids.append(id) }
        return Array(pieces(ids).filter { !$0.landscape && !taste.nopes.contains($0.id) }.prefix(3))
    }

    // MARK: The room

    func use(_ room: Room) {
        self.room = room
        Self.write(room, "room.json")
    }

    /// A photo of their own room, for the wall behind the art and for its colors. Stays on the phone.
    func useRoom(_ photo: CGImage) {
        guard let palette = RoomPicture.palette(photo) else { return }
        RoomPicture.keep(photo)
        use(Room(kind: .own, palette: palette))
    }
}
