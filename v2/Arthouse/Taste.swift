import Foundation

/// A piece of our own art, as the server lists it (functions/art.js).
struct ArtPiece: Codable, Identifiable, Hashable {
    let id: String
    let title: String
    let genre: String
    let tags: [String]
    /// The colors that fill most of it, biggest first, like "#e01020".
    let colors: [String]
    let credit: String?
    let landscape: Bool
    let sizes: [String]
    /// Pixels of `view`.
    let width: Int
    let height: Int
    let view: URL
    let thumb: URL
    /// Milliseconds since 1970.
    let addedAt: Double
    /// How much people liked it in the last seven days.
    let week: Int
}

/// A named row to browse, with the reason it is there. From the server (functions/rows.js), or made here.
struct ArtRow: Codable, Identifiable, Hashable {
    let id: String
    let title: String
    let why: String?
    /// IDs, best first.
    let pieces: [String]

    /// Fewer than this looks broken.
    static let least = 3
}

/// Learns what someone likes from what they do, and sorts the art by it. Stays on this phone.
/// Foundation only, so `v2/tests/run.sh` can check it. Screens only ask: they never do sums.
struct Taste: Codable, Equatable {
    enum Act: String, Codable, CaseIterable {
        case opened, skipped, hung, saved, ordered, notForMe

        /// A quick look says a little, hanging it on the wall says a lot.
        var weight: Double {
            switch self {
            case .opened: return 1
            case .skipped: return -0.5
            case .hung: return 3
            case .saved: return 4
            case .ordered: return 6
            case .notForMe: return -4
            }
        }
    }

    private(set) var words: [String: Double] = [:]
    private(set) var seen: [String: Double] = [:]
    private(set) var hidden: Set<String> = []
    private(set) var acts = 0
    /// What they last hung, saved or ordered, newest first.
    private(set) var loved: [String] = []

    /// Enough to go by: about three looks, or one picture on the wall.
    var knowsEnough: Bool { words.values.contains { $0 >= 3 } }

    mutating func learn(_ act: Act, _ piece: ArtPiece) {
        acts += 1
        for word in Taste.words(of: piece) { words[word] = min(max(words[word, default: 0] * 0.98 + act.weight * Taste.part(word), -20), 20) }
        seen[piece.id, default: 0] += 1
        if act == .notForMe {
            hidden.insert(piece.id)
            loved.removeAll { $0 == piece.id }
        }
        if act == .saved || act == .hung || act == .ordered {
            hidden.remove(piece.id)
            loved.removeAll { $0 == piece.id }
            loved = Array(([piece.id] + loved).prefix(10))
        }
    }

    /// What a piece is made of, for comparing: its genre, its tags and its main colors by name.
    static func words(of piece: ArtPiece) -> [String] {
        var all = ["genre:\(piece.genre)"] + piece.tags.map { "tag:\($0)" }
        for color in piece.colors.prefix(2) { if let name = Tone(hex: color)?.name { all.append("color:\(name)") } }
        var once = Set<String>()
        return all.filter { once.insert($0).inserted }
    }

    private static func part(_ word: String) -> Double {
        word.hasPrefix("genre:") ? 1 : word.hasPrefix("tag:") ? 0.6 : 0.3
    }

    func score(_ piece: ArtPiece) -> Double {
        let own = Taste.words(of: piece)
        guard !own.isEmpty else { return 0 }
        let liked = own.reduce(0) { $0 + words[$1, default: 0] * Taste.part($1) }
        // Seen again and again without being saved: let something else have the spot.
        return liked / Double(own.count).squareRoot() - 0.4 * seen[piece.id, default: 0]
    }

    // MARK: Lists for the screens

    /// "For you". Every fifth place goes to something from outside their style, so it can't get stuck.
    /// `day` picks the wild cards, so the list stays the same while someone scrolls.
    func forYou(_ art: [ArtPiece], day: Int) -> [ArtPiece] {
        let open = art.filter { !hidden.contains($0.id) }
        guard knowsEnough else { return Taste.topThisWeek(open) }
        let ranked = Taste.sorted(open) { score($0) }
        let liked = Set(words.filter { $0.key.hasPrefix("genre:") && $0.value > 0 }.map { String($0.key.dropFirst(6)) })
        var wild = Taste.sorted(ranked.filter { !liked.contains($0.genre) && seen[$0.id] == nil }) { Double(Taste.mix($0.id, day)) }
        var out: [ArtPiece] = []
        var used = Set<String>()
        var next = ranked.makeIterator()
        while out.count < ranked.count {
            if out.count % 5 == 4, let card = wild.first(where: { !used.contains($0.id) }) {
                wild.removeAll { $0.id == card.id }
                used.insert(card.id)
                out.append(card)
                continue
            }
            guard let piece = next.next() else { break }
            if used.insert(piece.id).inserted { out.append(piece) }
        }
        return out
    }

    /// Rows like "Because bruh", for the last things they hung or saved. No piece shows in two of them.
    func because(_ art: [ArtPiece], most: Int = 2) -> [ArtRow] {
        var used = Set(loved)
        var rows: [ArtRow] = []
        for piece in loved.compactMap({ id in art.first { $0.id == id } }) where rows.count < most {
            let close = Taste.like(piece, in: art, most: 40).filter { !used.contains($0.id) && !hidden.contains($0.id) }.prefix(12)
            guard close.count >= ArtRow.least else { continue }
            used.formUnion(close.map(\.id))
            rows.append(ArtRow(id: "because-\(piece.id)", title: "Because \(piece.title.lowercased())", why: "You liked it", pieces: close.map(\.id)))
        }
        return rows
    }

    /// "Top this week", newest first where nothing sets them apart.
    static func topThisWeek(_ art: [ArtPiece]) -> [ArtPiece] { sorted(art) { Double($0.week) } }

    /// "More like this": the pieces with the most in common, the piece itself left out.
    /// One shared color alone isn't enough.
    static func like(_ piece: ArtPiece, in art: [ArtPiece], most: Int = 12) -> [ArtPiece] {
        let own = Set(words(of: piece))
        func close(_ other: ArtPiece) -> Double { words(of: other).filter(own.contains).reduce(0) { $0 + part($1) } }
        return Array(sorted(art.filter { $0.id != piece.id && close($0) >= 0.5 }, by: close).prefix(most))
    }

    /// "Match my room": art whose main colors sit well with the ones in the room, like "#d8d0c4".
    static func match(room: [String], in art: [ArtPiece]) -> [ArtPiece] {
        let tones = room.compactMap(Tone.init(hex:))
        guard !tones.isEmpty else { return art }
        return sorted(art) { piece in
            let own = piece.colors.prefix(3).compactMap(Tone.init(hex:))
            guard !own.isEmpty else { return -1000 }
            // Each of the piece's colors is as good as its best partner in the room.
            return own.reduce(0.0) { sum, tone in sum + (tones.map(tone.fit).max() ?? 0) } / Double(own.count)
        }
    }

    /// Search and genre together. Every word has to be found in the title, the genre, a tag or a color.
    static func find(_ text: String, genre: String? = nil, in art: [ArtPiece]) -> [ArtPiece] {
        let asked = text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        return art.filter { piece in
            if let genre, piece.genre != genre { return false }
            let colors = piece.colors.compactMap { Tone(hex: $0)?.name }
            let own = ([piece.title, piece.genre] + piece.tags + colors).joined(separator: " ").lowercased()
                .split { !$0.isLetter && !$0.isNumber }.map(String.init)
            return asked.allSatisfy { word in own.contains { $0.hasPrefix(word) } }
        }
    }

    /// The genres there are, the biggest first.
    static func genres(_ art: [ArtPiece]) -> [String] {
        Dictionary(grouping: art, by: \.genre).map { (name: $0.key, count: $0.value.count) }
            .sorted { $0.count == $1.count ? $0.name < $1.name : $0.count > $1.count }.map(\.name)
    }

    /// Highest first. Ties go to the newest, then by id, so the order never jumps about.
    private static func sorted(_ art: [ArtPiece], by value: (ArtPiece) -> Double) -> [ArtPiece] {
        art.map { (piece: $0, value: value($0)) }.sorted { a, b in
            if a.value != b.value { return a.value > b.value }
            if a.piece.addedAt != b.piece.addedAt { return a.piece.addedAt > b.piece.addedAt }
            return a.piece.id < b.piece.id
        }.map(\.piece)
    }

    /// A number that looks random but is the same for the same piece on the same day.
    private static func mix(_ id: String, _ day: Int) -> UInt32 {
        var sum: UInt32 = 2_166_136_261
        for byte in "\(id) \(day)".utf8 { sum = (sum ^ UInt32(byte)) &* 16_777_619 }
        return sum
    }
}

/// A color as people see it: which hue, how strong, how light.
struct Tone: Equatable {
    /// 0 to 360.
    let hue: Double
    /// 0 to 1.
    let strength: Double
    let light: Double

    init(red: Double, green: Double, blue: Double) {
        let top = max(red, green, blue), low = min(red, green, blue), span = top - low
        light = (top + low) / 2
        strength = span == 0 ? 0 : span / (1 - abs(2 * light - 1))
        var turn = 0.0
        if span > 0 {
            if top == red { turn = (green - blue) / span } else if top == green { turn = 2 + (blue - red) / span } else { turn = 4 + (red - green) / span }
        }
        hue = (turn * 60 + 360).truncatingRemainder(dividingBy: 360)
    }

    init?(hex: String) {
        guard hex.hasPrefix("#"), hex.count == 7, let number = Int(hex.dropFirst(), radix: 16) else { return nil }
        self.init(red: Double(number >> 16) / 255, green: Double((number >> 8) & 255) / 255, blue: Double(number & 255) / 255)
    }

    /// Greys, browns, whites and blacks go with everything.
    var isQuiet: Bool { strength < 0.18 || light > 0.93 || light < 0.08 }

    var name: String {
        if light > 0.88 && strength < 0.5 || light > 0.95 { return "white" }
        if light < 0.12 { return "black" }
        if strength < 0.12 { return "gray" }
        switch hue {
        case ..<15, 345...: return light > 0.7 ? "pink" : "red"
        case ..<45: return light < 0.45 ? "brown" : "orange"
        case ..<70: return "yellow"
        case ..<165: return "green"
        case ..<200: return "teal"
        case ..<255: return "blue"
        case ..<290: return "purple"
        default: return "pink"
        }
    }

    /// 0 to 1: near the same hue, or across from it, looks meant. A little off looks like a mistake.
    func fit(_ other: Tone) -> Double {
        if isQuiet || other.isQuiet { return 0.6 }
        let apart = abs(hue - other.hue)
        let turn = min(apart, 360 - apart)
        if turn <= 25 { return 1 - turn / 125 }
        if turn >= 150 { return 0.75 }
        return 0.25
    }
}
