import Foundation

/// What this phone has learned about its owner. Never leaves it.
struct Taste: Codable, Equatable {
    /// What they do, and how much it says. The design file in the brain has the reasons for the numbers.
    enum Act: String, CaseIterable {
        case untapped, passed, skipped, nah, notMyStyle, looked, opened, sized, saved, hung, ordered

        var worth: Double {
            switch self {
            case .untapped: return -0.2 // in "Tap 3 you'd actually hang"
            case .passed: return -0.35
            case .skipped: return -1
            case .nah: return -1.5 // a nope in the deck
            case .notMyStyle: return -4
            case .looked: return 0.6
            case .opened: return 1
            case .sized: return 1.5
            case .saved, .hung: return 3
            case .ordered: return 5
            }
        }
    }

    /// How much they like each thing a piece is made of, like "g:funny" or "c:blue".
    var weights: [String: Double] = [:]
    var taps = 0
    /// Pieces they said yep or nope to in the deck, and when, counted up.
    var judged: [String: Int] = [:]
    /// Newest first.
    var likes: [String] = []
    /// "Not my style": never again, and nothing close to it for a while.
    var nopes: [String] = []
    /// A nope in the deck is softer: only this piece leaves "For you".
    var left: [String] = []

    /// Enough to fill a "For you" with.
    var knowsEnough: Bool { taps > 2 && !likes.isEmpty }
}

/// Sorts the art for one person. All of it runs on the phone, and none of it needs other users.
/// Foundation only, so `v2/tests/run.sh` can check it. Worked out in the tappable version first; the
/// numbers in the tests come from there.
struct ArtEngine {
    let art: [ArtPiece]
    let by: [String: ArtPiece]
    private let facts: [String: Facts]
    private let rarity: [String: Double]

    private struct Facts {
        let keys: [String]
        let set: Set<String>
        let shades: [(lab: Lab, share: Double)]
        let colors: [String]
    }

    init(_ art: [ArtPiece]) {
        self.art = art
        by = Dictionary(art.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var facts: [String: Facts] = [:]
        var often: [String: Int] = [:]
        for piece in art {
            let shades = piece.colors.compactMap { shade in Lab(hex: shade.hex).map { (lab: $0, share: shade.share) } }
            var colors: [String] = []
            for shade in shades where shade.share > 0.045 {
                let name = shade.lab.name
                if !colors.contains(name) { colors.append(name) }
            }
            var keys = piece.genres.map { "g:\($0)" }
            keys.append("v:\(piece.mood)")
            keys += piece.tags.map { "t:\($0)" }
            keys.append("s:\(piece.source)")
            keys += colors.prefix(3).map { "c:\($0)" }
            for key in keys { often[key, default: 0] += 1 }
            facts[piece.id] = Facts(keys: keys, set: Set(keys), shades: shades, colors: colors)
        }
        self.facts = facts
        let kinds: [Character: Double] = ["g": 1.6, "v": 1.2, "t": 0.5, "s": 0.7, "c": 0.8]
        let count = Double(art.count)
        rarity = Dictionary(uniqueKeysWithValues: often.map { key, n in (key, log(1 + count / Double(n)) * (kinds[key.first ?? "t"] ?? 0.5)) })
    }

    private func rare(_ key: String) -> Double { rarity[key] ?? 0 }
    func colors(_ piece: ArtPiece) -> [String] { facts[piece.id]?.colors ?? [] }

    // MARK: Comparing

    /// 0 to 1: how much two pieces have in common. Sharing something rare counts more.
    func alike(_ one: ArtPiece, _ two: ArtPiece) -> Double {
        guard let a = facts[one.id], let b = facts[two.id] else { return 0 }
        var both = 0.0, first = 0.0, second = 0.0
        for key in a.keys {
            let weight = rare(key) * rare(key)
            first += weight
            if b.set.contains(key) { both += weight }
        }
        for key in b.keys { second += rare(key) * rare(key) }
        return first * second > 0 ? both / (first * second).squareRoot() : 0
    }

    func learn(_ taste: inout Taste, _ act: Taste.Act, _ id: String) {
        guard let own = facts[id] else { return }
        for key in taste.weights.keys { taste.weights[key]? *= 0.985 } // older taps fade
        let root = Double(own.keys.count).squareRoot()
        for key in own.keys { taste.weights[key, default: 0] += act.worth * rare(key) / root }
        taste.taps += 1
        if act.worth >= 1, !taste.likes.contains(id) { taste.likes = Array(([id] + taste.likes).prefix(60)) }
        if act == .nah, !taste.left.contains(id) { taste.left.insert(id, at: 0) }
        if act.worth >= 3 {
            taste.nopes.removeAll { $0 == id }
            taste.left.removeAll { $0 == id }
        }
        if act == .notMyStyle {
            taste.nopes = Array(([id] + taste.nopes.filter { $0 != id }).prefix(200))
            taste.likes.removeAll { $0 == id }
        }
    }

    func score(_ taste: Taste, _ piece: ArtPiece) -> Double {
        guard let own = facts[piece.id], !own.keys.isEmpty else { return 0 }
        let sum = own.keys.reduce(0) { $0 + (taste.weights[$1] ?? 0) * rare($1) }
        return sum / Double(own.keys.count).squareRoot()
    }

    /// Turned down, or very close to one of the last eight that were.
    func blocked(_ taste: Taste, _ piece: ArtPiece) -> Bool {
        if taste.nopes.contains(piece.id) { return true }
        return taste.nopes.prefix(8).contains { id in by[id].map { alike($0, piece) > 0.62 } ?? false }
    }

    // MARK: Rooms

    /// Shares a color with the room and stands out from the wall.
    func fit(_ room: RoomPalette, _ piece: ArtPiece) -> Double {
        guard let wall = Lab(hex: room.wall), let shades = facts[piece.id]?.shades else { return 0 }
        let accents = room.accents.compactMap(Lab.init(hex:))
        var best = 0.0
        var out = 0.0
        for shade in shades {
            for accent in accents {
                let near = max(0, 1 - shade.lab.far(accent) / 38)
                let loud = min(1, 0.45 + accent.strength / 60)
                let big = min(1, 0.55 + shade.share * 1.6)
                best = max(best, near * loud * big)
            }
            out += shade.share * min(1, shade.lab.far(wall) / 45)
        }
        return 0.72 * best + 0.28 * out
    }

    func match(_ room: RoomPalette) -> [ArtPiece] { ArtEngine.sorted(art) { fit(room, $0) } }

    // MARK: Lists

    func moreLike(_ piece: ArtPiece) -> [ArtPiece] { ArtEngine.sorted(art.filter { $0.id != piece.id }) { alike(piece, $0) } }

    /// Their taste, never three alike in a row, every fifth a wild card.
    func forYou(_ taste: Taste, most: Int = 8) -> [ArtPiece] {
        var pool = art.filter { !blocked(taste, $0) && !taste.left.contains($0.id) && $0.id != taste.likes.first }
        let liked = taste.likes.prefix(5).compactMap { by[$0] }
        var out: [ArtPiece] = []
        while out.count < most, !pool.isEmpty {
            if out.count % 5 == 4 {
                pool = ArtEngine.sorted(pool) { piece in -(liked.map { alike($0, piece) }.max() ?? 0) }
                out.append(pool.remove(at: pool.firstIndex { score(taste, $0) > -1.5 } ?? 0))
            } else {
                let last = Array(out.suffix(3))
                pool = ArtEngine.sorted(pool) { piece in score(taste, piece) - 1.6 * (last.map { alike($0, piece) }.max() ?? 0) }
                out.append(pool.removeFirst())
            }
        }
        return out
    }

    /// The least like what they liked, for a row of surprises.
    func wild(_ taste: Taste) -> [ArtPiece] {
        guard let liked = taste.likes.first.flatMap({ by[$0] }) else { return [] }
        return ArtEngine.sorted(art.filter { !blocked(taste, $0) && $0.id != liked.id }) { -alike(liked, $0) }
    }

    /// The liked piece that is the reason for this one, if there is one.
    func because(_ taste: Taste, _ piece: ArtPiece) -> ArtPiece? {
        let liked = ArtEngine.sorted(taste.likes.filter { $0 != piece.id }.compactMap { by[$0] }) { alike($0, piece) }
        return liked.first.flatMap { alike($0, piece) > 0.16 ? $0 : nil }
    }

    /// Why the wall shows a piece.
    enum Why: Equatable { case like(String), wild }

    /// Swiping on the wall: more like the one they opened, every fifth a wild card. `shown` is what
    /// they have been through, that one first.
    func after(_ taste: Taste, anchor: ArtPiece, shown: [String]) -> (piece: ArtPiece, why: Why)? {
        let pool = art.filter { !shown.contains($0.id) && !blocked(taste, $0) }
        guard !pool.isEmpty else { return nil }
        if shown.count % 5 == 4 {
            let liked = taste.likes.prefix(5).compactMap { by[$0] }
            let far = pool.filter { score(taste, $0) > -1.5 && alike(anchor, $0) < 0.2 }
            if let card = ArtEngine.sorted(far, by: { piece in -(liked.map { alike($0, piece) }.max() ?? 0) }).first { return (card, .wild) }
        }
        let last = shown.last.flatMap { by[$0] } ?? anchor
        let best = ArtEngine.sorted(pool) { piece in
            var value = 4 * alike(anchor, piece) + 0.12 * score(taste, piece)
            if taste.left.contains(piece.id) { value -= 2 }
            if alike(last, piece) > 0.8 { value -= 0.6 }
            return value
        }
        guard let next = best.first else { return nil }
        return (next, .like(anchor.id))
    }

    /// A varied handful: `lean` of every three close to their taste, the rest as different from each
    /// other, and from `had`, as they can be.
    func spread(_ taste: Taste, _ art: [ArtPiece], _ count: Int, lean: Int, had: [ArtPiece] = []) -> [ArtPiece] {
        var pool = art
        var out: [ArtPiece] = []
        func apart(_ piece: ArtPiece) -> Double { (had + out).map { alike(piece, $0) }.max() ?? 0 }
        while out.count < count, !pool.isEmpty {
            if !taste.likes.isEmpty, out.count % 3 < lean {
                pool = ArtEngine.sorted(pool) { score(taste, $0) - 1.5 * apart($0) }
            } else {
                // The most different first. Taste only settles a tie, so it is sorted on before.
                pool = ArtEngine.sorted(ArtEngine.sorted(pool) { score(taste, $0) }) { -apart($0) }
            }
            out.append(pool.removeFirst())
        }
        return out
    }

    /// The deck of the day: a third near their taste, the rest to find out more. Nothing they already
    /// answered or have, until there is nothing else left.
    func deck(_ taste: Taste, not saved: [String], _ count: Int) -> [ArtPiece] {
        let open = art.filter { !blocked(taste, $0) }
        let fresh = open.filter { taste.judged[$0.id] == nil && !saved.contains($0.id) }
        let cards = spread(taste, fresh, count, lean: 1)
        guard cards.count < count else { return cards }
        let again = open.filter { piece in !cards.contains(piece) && !saved.contains(piece.id) }
        return cards + ArtEngine.sorted(again) { -Double(taste.judged[$0.id] ?? 0) }.prefix(count - cards.count)
    }

    /// What these have in common: the mood most of them share, and up to three genres.
    func vibe(_ art: [ArtPiece]) -> (mood: String, genres: [String])? {
        guard !art.isEmpty else { return nil }
        func most(_ all: [String]) -> [String] {
            var count: [String: Int] = [:]
            var order: [String] = []
            for one in all {
                if count[one] == nil { order.append(one) }
                count[one, default: 0] += 1
            }
            return order.enumerated().sorted { (count[$0.element] ?? 0, -$0.offset) > (count[$1.element] ?? 0, -$1.offset) }.map(\.element)
        }
        let genres = most(art.flatMap(\.genres)).compactMap { id in Genre.all.first { $0.id == id }?.name }
        return (most(art.map(\.mood)).first ?? "", Array(genres.prefix(3)))
    }

    /// The genres with enough in them, in our own order.
    func genres(least: Int = 3) -> [Genre] {
        Genre.all.filter { genre in art.lazy.filter { $0.genres.contains(genre.id) }.count >= least }
    }

    /// Every genre with what's in it for them. No poster covers two.
    func shelves(_ taste: Taste) -> [GenreShelf] {
        var used: Set<String> = []
        return genres().compactMap { genre in
            let inside = pieces(genre: genre.id, taste)
            let free = inside.filter { !used.contains($0.id) }
            let own = free.filter { $0.genres.first == genre.id }
            guard let cover = free.first(where: { $0.id == genre.cover }) ?? own.first(where: \.pick) ?? own.first ?? free.first(where: \.pick) ?? free.first ?? inside.first else { return nil }
            used.insert(cover.id)
            return GenreShelf(genre: genre, cover: cover, count: inside.count)
        }
    }

    func pieces(genre: String, _ taste: Taste) -> [ArtPiece] {
        ArtEngine.sorted(art.filter { $0.genres.contains(genre) && !blocked(taste, $0) }) { score(taste, $0) }
    }

    /// Highest first. Ties stay in the order they came in.
    static func sorted(_ art: [ArtPiece], by value: (ArtPiece) -> Double) -> [ArtPiece] {
        let valued: [(at: Int, piece: ArtPiece, value: Double)] = art.enumerated().map { (at: $0.offset, piece: $0.element, value: value($0.element)) }
        return valued.sorted { $0.value == $1.value ? $0.at < $1.at : $0.value > $1.value }.map(\.piece)
    }
}

/// "Tap 3 you'd actually hang": nine pictures, and a refresh that swaps the ones nobody tapped.
struct PickThree {
    static let slots = 9
    static let need = 3

    private let engine: ArtEngine
    private(set) var shown: [String]
    private(set) var picked: [String] = []
    /// How often each was offered.
    private var offered: [String: Int] = [:]

    /// Starts with nine that are as different from each other as they can be, so the taps say a lot.
    init(_ engine: ArtEngine) {
        self.engine = engine
        let ours = engine.art.filter(\.pick)
        shown = engine.spread(Taste(), ours.count >= PickThree.slots ? ours : engine.art, PickThree.slots, lean: 0).map(\.id)
        for id in shown { offered[id] = 1 }
    }

    var isDone: Bool { picked.count >= PickThree.need }
    var toGo: Int { max(PickThree.need - picked.count, 0) }

    /// More than three is fine.
    mutating func tap(_ id: String) {
        if let at = picked.firstIndex(of: id) { picked.remove(at: at) } else if shown.contains(id) { picked.append(id) }
    }

    /// Worked out again each time, so a tap that was taken back leaves nothing behind.
    var taste: Taste {
        var taste = Taste()
        for piece in engine.art where offered[piece.id] != nil && !picked.contains(piece.id) { engine.learn(&taste, .untapped, piece.id) }
        for id in picked { engine.learn(&taste, .saved, id) }
        return taste
    }

    /// New ones in the places nobody tapped; tapped ones stay where they are. With something tapped,
    /// two of every three new ones lean toward it. A picture comes back only after all the others.
    mutating func refresh() {
        let free = shown.filter { !picked.contains($0) }.count
        let others = engine.art.filter { !shown.contains($0.id) }
        let least = others.map { offered[$0.id] ?? 0 }.min() ?? 0
        var pool = others.filter { (offered[$0.id] ?? 0) == least }
        if pool.count < free {
            let more = ArtEngine.sorted(others.filter { (offered[$0.id] ?? 0) != least }) { -Double(offered[$0.id] ?? 0) }
            pool += more.prefix(free - pool.count)
        }
        var fresh = engine.spread(taste, pool, free, lean: picked.isEmpty ? 0 : 2, had: picked.compactMap { engine.by[$0] }).map(\.id)
        shown = shown.map { picked.contains($0) || fresh.isEmpty ? $0 : fresh.removeFirst() }
        for id in shown where !picked.contains(id) { offered[id, default: 0] += 1 }
    }
}
