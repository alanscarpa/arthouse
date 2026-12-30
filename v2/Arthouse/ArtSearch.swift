import Foundation

/// Finds art from plain words: "blue abstract", "cats", "something for the kitchen under $40".
/// Fixes typos. Never empty: with nothing exact it says so and shows the closest. Foundation only.
struct ArtSearch {
    struct Answer: Equatable {
        var exact: [String] = []
        /// Shown under "closest", when little or nothing fits.
        var near: [String] = []
        /// Words we have nothing for, like "pizza", though something is close.
        var missing: [String] = []
        /// What a typo was read as.
        var fixed: [String] = []
        /// Dollars, from "under $40".
        var under: Int?
    }

    private let engine: ArtEngine
    private let known: Set<String>

    init(_ engine: ArtEngine) {
        self.engine = engine
        var known = Set(ArtSearch.same.keys).union(ArtSearch.close.keys).union(Lab.names.map(\.name))
        for piece in engine.art {
            let words = piece.genres + [piece.mood] + piece.tags + piece.rooms + ArtSearch.words("\(piece.title) \(piece.credit ?? "")")
            for word in words where word.count > 2 { known.insert(word) }
        }
        self.known = known
    }

    func find(_ text: String, _ taste: Taste = Taste()) -> Answer {
        var answer = Answer()
        var asked = text.lowercased()
        if let (price, rest) = ArtSearch.price(asked) { (answer.under, asked) = (price, rest) }
        let raw = ArtSearch.words(asked).filter { !ArtSearch.stop.contains($0) }
        let fixed = raw.map(fix)
        for (was, now) in zip(raw, fixed) where was != now && now != ArtSearch.single(was) { answer.fixed.append(now) }
        let loose = fixed.filter { ArtSearch.close[$0] != nil && !tagged($0) }
        let terms = fixed.map { word in tagged(word) ? word : ArtSearch.same[word] ?? ArtSearch.close[word] ?? word }

        let rated = engine.art.map { piece -> (piece: ArtPiece, hits: Int, value: Double) in
            let values = terms.map { value(piece, $0) }
            let nudge = max(-0.2, min(0.2, engine.score(taste, piece) / 40))
            return (piece, values.filter { $0 > 0 }.count, values.reduce(0, +) + nudge)
        }
        let order = rated.enumerated().sorted { one, two in
            if one.element.hits != two.element.hits { return one.element.hits > two.element.hits }
            if one.element.value != two.element.value { return one.element.value > two.element.value }
            return one.offset < two.offset
        }.map(\.element)
        let all = order.map(\.piece)
        let full = terms.isEmpty ? all : order.filter { $0.hits == terms.count }.map(\.piece)
        let some = order.filter { $0.hits > 0 && $0.hits < terms.count }.map(\.piece)

        let partly = some.isEmpty ? all : some
        var near: [ArtPiece] = []
        if !loose.isEmpty {
            answer.missing = loose
            near = full.isEmpty ? partly : full
        } else {
            answer.exact = full.map(\.id)
            if let first = full.first, some.isEmpty, full.count < 4 {
                near = Array(engine.moreLike(first).prefix(6))
            } else if full.count < 4 {
                near = partly
            }
        }
        answer.near = Array(near.map(\.id).filter { !answer.exact.contains($0) }.prefix(8))
        return answer
    }

    /// How well one word fits a piece, 0 to 1.
    private func value(_ piece: ArtPiece, _ word: String) -> Double {
        let colors = engine.colors(piece)
        if piece.genres.contains(word) || colors.first == word { return 1 }
        if piece.tags.contains(word) { return 0.95 }
        if piece.mood == word { return 0.9 }
        if colors.contains(word) || piece.rooms.contains(word) { return 0.8 }
        if let family = ArtSearch.family[word], colors.prefix(4).contains(where: family.contains) { return 0.7 }
        return word.count > 2 && "\(piece.title) \(piece.credit ?? "")".lowercased().contains(word) ? 1 : 0
    }

    /// Some art has exactly this tag, so nothing needs to stand in for the word.
    private func tagged(_ word: String) -> Bool { engine.art.contains { $0.tags.contains(word) } }

    // MARK: Words

    private static func words(_ text: String) -> [String] {
        text.lowercased().replacingOccurrences(of: "’", with: "'").split { !($0.isLetter || $0.isNumber || $0 == "'") }.map(String.init)
    }

    private static func single(_ word: String) -> String { word.hasSuffix("s") ? String(word.dropLast()) : word }

    /// "under $40", "less than 40" or just "$40", and the text without it.
    static func price(_ text: String) -> (Int, String)? {
        guard let regex = try? NSRegularExpression(pattern: "(?:under|below|less than|max|up to|<)\\s*\\$?\\s*(\\d{1,4})|\\$\\s*(\\d{1,4})") else { return nil }
        let whole = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, range: whole), let all = Range(match.range, in: text) else { return nil }
        let found = Range(match.range(at: 1), in: text) ?? Range(match.range(at: 2), in: text)
        guard let digits = found, let price = Int(text[digits]) else { return nil }
        return (price, text.replacingCharacters(in: all, with: " "))
    }

    private func fix(_ word: String) -> String {
        if known.contains(word) || word.count < 4 { return word }
        let single = ArtSearch.single(word)
        if known.contains(single) { return single }
        var best = word
        var least = word.count > 6 ? 2.5 : 1.5
        for other in known.sorted() where other.count >= 3 {
            let steps = Double(ArtSearch.steps(word, other)) + (other.first == word.first ? 0 : 0.4)
            if steps < least { (best, least) = (other, steps) }
        }
        return best
    }

    /// How many letters have to change, move or go to get from one word to the other.
    static func steps(_ one: String, _ two: String) -> Int {
        let a = Array(one), b = Array(two)
        if abs(a.count - b.count) > 2 { return 9 }
        var before: [Int] = []
        var row = Array(0...b.count)
        for i in 1...max(a.count, 1) where i <= a.count {
            var now = [i]
            for j in 1...max(b.count, 1) where j <= b.count {
                var least = min(row[j] + 1, now[j - 1] + 1, row[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
                if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] { least = min(least, before[j - 2] + 1) }
                now.append(least)
            }
            (before, row) = (row, now)
        }
        return row[b.count]
    }

    private static let stop = Set("a an the for my of in on with and or some something art print prints poster posters picture pictures wall room that is to me i want".split(separator: " ").map(String.init))

    /// Other words for a genre, a mood, a room or a tag.
    private static let same: [String: String] = table("""
    cat cats kitty kitten=cat; dogs puppy=dog; remixed warhol=remix; pets pet animal=animals; joke meme memes hilarious silly=funny; quote quotes text saying typography=words;
    shapes modern geometric=abstract; japanese anime tokyo=japan; museum classic classics painting paintings bangers=famous;
    floral flower botanical=flowers; plants=plant; vintage seventies 70s groovy=retro; galaxy planet stars moon astronaut=space;
    food cooking foodie=snacks; mountains=mountain; landscape landscapes outdoors=nature; minimalist simple=minimal; calm relaxing cozy peaceful=chill;
    bright bold colorful colourful=loud; trippy=weird; dark=moody; vinyl record party=music; grey gray monochrome=black; cream=beige;
    toilet=bathroom; college=dorm; lounge couch=living; desk=office; entryway=hallway; sleep sleepy nap=tired; clothes=laundry
    """)

    /// Things we may not have, and the closest we do.
    private static let close: [String: String] = table("""
    bird birds cow frog=animals; car cars movie movies=retro; beer wine coffee pizza taco=snacks;
    mushroom mushrooms=nature; sports football basketball soccer=loud
    """)

    private static let family: [String: Set<String>] = [
        "blue": ["navy", "teal"], "green": ["teal"], "yellow": ["gold"], "red": ["orange"], "brown": ["gold"],
        "white": ["beige"], "orange": ["gold"], "purple": ["navy"],
    ]

    private static func table(_ text: String) -> [String: String] {
        var out: [String: String] = [:]
        for part in text.split(separator: ";") {
            let sides = part.split(separator: "=")
            guard sides.count == 2 else { continue }
            let to = sides[1].trimmingCharacters(in: .whitespacesAndNewlines)
            for word in sides[0].split(whereSeparator: \.isWhitespace) where String(word) != to { out[String(word)] = to }
        }
        return out
    }
}
