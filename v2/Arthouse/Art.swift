import Foundation

/// A piece of our own art, as the server lists it (functions/art.js). The app brings some of its own
/// (Starter/), so there is something to hang before the server is on and without a connection.
struct ArtPiece: Codable, Identifiable, Hashable {
    struct Shade: Codable, Hashable {
        /// Like "#e01020".
        let hex: String
        /// How much of the picture it fills, 0 to 1.
        let share: Double
    }

    let id: String
    let title: String
    /// One to three, the main one first.
    let genres: [String]
    /// loud, chill, moody, weird or cute.
    let mood: String
    let tags: [String]
    let rooms: [String]
    let source: String
    /// Biggest first.
    let colors: [Shade]
    let credit: String?
    let pick: Bool
    let landscape: Bool
    /// The sizes it can be printed in.
    let sizes: [String]
    /// Pixels of `view`.
    let width: Int
    let height: Int
    /// A web address, or the name of a file in the app.
    let view: String
    let thumb: String
    /// Sharper, for looking at it full screen. Not the file that gets printed.
    var big: String?
    /// Milliseconds since 1970.
    let addedAt: Double
    /// How much people liked it in the last seven days.
    let week: Int

    static func address(_ place: String) -> URL? {
        if place.hasPrefix("https://") { return URL(string: place) }
        return Bundle.main.url(forResource: place, withExtension: nil)
    }

    /// How the title reads in the middle of a line: "Because long day".
    var spoken: String {
        let short = title.hasPrefix("The ") ? String(title.dropFirst(4)) : title
        return short.prefix(1).lowercased() + short.dropFirst()
    }
}

/// A named row to browse, with the reason it is there. From the server (functions/rows.js), or made
/// on the phone for one person.
struct ArtRow: Codable, Identifiable, Hashable {
    let id: String
    let title: String
    let why: String?
    /// IDs, best first.
    let pieces: [String]
    /// Or lists of IDs to hang side by side.
    var sets: [[String]]?

    /// Fewer than this looks broken.
    static let least = 3
    /// The server's first row has numbers next to the art, once they mean something.
    var isRanked: Bool { id == "top-sellers" || id == "most-hung" }
}

struct ArtList: Codable {
    let art: [ArtPiece]
    let rows: [ArtRow]

    static var starter: ArtList {
        guard let url = Bundle.main.url(forResource: "starter", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let list = try? JSONDecoder().decode(ArtList.self, from: data) else { return ArtList(art: [], rows: []) }
        return list
    }
}

/// The names people pick from. A genre shows once it has enough in it.
struct Genre: Identifiable, Equatable {
    let id: String
    let name: String

    /// The poster on its tile in the menu, while we have it. Without one, the menu picks.
    var cover: String?

    static let all: [Genre] = named.map { Genre(id: $0.0, name: $0.1, cover: $0.2) }

    private static let named: [(String, String, String?)] = [
        ("funny", "Funny", "fine-dining"), ("animals", "Cats & co", "it-fits"), ("abstract", "Abstract", "wobbly-floor"), ("words", "Words", "brb"),
        ("snacks", "Snacks", "nailed-it"), ("japan", "Japan", "wave-loud"), ("nature", "Outside", "nobody-here"), ("retro", "Retro", "echo"),
        ("flowers", "Flowers", "sunflowers-loud"), ("remix", "Remixes", nil), ("famous", "Old bangers", "starry-loud"),
        ("space", "Space", "personal-space"), ("music", "Music", nil), ("minimal", "Minimal", nil),
    ]
}

/// A genre as a tile: a poster to show, and how many there are.
struct GenreShelf: Identifiable {
    let genre: Genre
    let cover: ArtPiece
    let count: Int
    var id: String { genre.id }
}

/// How much wider to draw the tabs in a line that scrolls, so that the one at the right edge of the
/// screen is cut about in half. A line that happens to end between two tabs looks like all there is.
enum TabFit {
    static let most = 32

    /// `widths` are the tabs' own, `lead` is the space before the first one. The answer goes on every tab.
    static func extra(_ widths: [Double], gap: Double, lead: Double, shown: Double) -> Double {
        var best = (extra: 0.0, off: Double.infinity)
        for step in 0...most {
            guard let part = cut(widths, extra: Double(step), gap: gap, lead: lead, shown: shown) else { break }
            let off = abs(part - 0.55)
            if off < best.off - 0.001 { best = (Double(step), off) }
        }
        return best.extra
    }

    /// How much of the tab at the edge shows, 0 to 1. Nil when they all fit.
    static func cut(_ widths: [Double], extra: Double, gap: Double, lead: Double, shown: Double) -> Double? {
        var x = lead
        for width in widths {
            if x + width + extra > shown { return max(shown - x, 0) / (width + extra) }
            x += width + extra + gap
        }
        return nil
    }
}
