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

    static let all = [
        ("funny", "Funny"), ("abstract", "Abstract"), ("words", "Words"), ("animals", "Cats & co"), ("snacks", "Snacks"),
        ("japan", "Japan"), ("nature", "Outside"), ("retro", "Retro"), ("flowers", "Flowers"), ("remix", "Remixes"), ("famous", "Old bangers"),
        ("space", "Space"), ("music", "Music"), ("minimal", "Minimal"),
    ].map { Genre(id: $0.0, name: $0.1) }
}
