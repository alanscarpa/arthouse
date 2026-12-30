import CoreGraphics
import SwiftUI
import ImageIO

/// The art to look at, and what this person likes. The list is kept on the phone, so the app opens
/// with something on the screen even without a connection.
@MainActor
final class Gallery: ObservableObject {
    @Published private(set) var art: [ArtPiece] = []
    /// The server's rows, the top one first.
    @Published private(set) var rows: [ArtRow] = []
    @Published private(set) var taste = Taste()
    @Published private(set) var saved: [String] = []
    /// What the server hasn't heard yet, for "top this week".
    private var liked: [String: Set<String>] = [:]

    private static let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    private static var listFile: URL { folder.appendingPathComponent("art.json") }
    private static var tasteFile: URL { folder.appendingPathComponent("taste.json") }
    private static let savedKey = "saved.art"

    init() {
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: Self.listFile), let old = try? JSONDecoder().decode(List.self, from: data) { (art, rows) = (old.art, old.rows) }
        if let data = try? Data(contentsOf: Self.tasteFile), let old = try? JSONDecoder().decode(Taste.self, from: data) { taste = old }
        saved = UserDefaults.standard.stringArray(forKey: Self.savedKey) ?? []
    }

    private struct List: Codable {
        let art: [ArtPiece]
        let rows: [ArtRow]
    }

    func load() async {
        guard Backend.isReady else { return }
        do {
            let list = try JSONDecoder().decode(List.self, from: try await Backend.call("GET", "v1/art"))
            (art, rows) = (list.art, list.rows)
            try? JSONEncoder().encode(list).write(to: Self.listFile, options: .atomic)
        } catch {
            PhoneLog.step("art list not loaded", ["error": LogText.reason(error), "kept": art.count])
        }
    }

    // MARK: Lists

    /// What the front page shows, in order: the server's top row ("Our picks", "Most hung" or "Top
    /// sellers"), then this person's own rows, then the rest of the server's.
    var browse: [ArtRow] {
        var mine: [ArtRow] = []
        if taste.knowsEnough { mine.append(ArtRow(id: "for-you", title: "For you", why: nil, pieces: forYou.prefix(20).map(\.id))) }
        mine += taste.because(art)
        if !saved.isEmpty { mine.append(ArtRow(id: "saved", title: "Saved", why: nil, pieces: savedPieces.map(\.id))) }
        return Array(rows.prefix(1)) + mine + Array(rows.dropFirst())
    }

    func pieces(_ row: ArtRow) -> [ArtPiece] { row.pieces.compactMap { id in art.first { $0.id == id } } }

    static var today: Int { Int(Date().timeIntervalSince1970 / 86_400) }

    var forYou: [ArtPiece] { taste.forYou(art, day: Self.today) }
    var topThisWeek: [ArtPiece] { Taste.topThisWeek(art) }
    var genres: [String] { Taste.genres(art) }
    var savedPieces: [ArtPiece] { saved.compactMap { id in art.first { $0.id == id } } }
    func find(_ text: String, genre: String?) -> [ArtPiece] { Taste.find(text, genre: genre, in: genre == nil && text.isEmpty ? forYou : Taste.topThisWeek(art)) }
    func like(_ piece: ArtPiece) -> [ArtPiece] { Taste.like(piece, in: art) }
    func match(room: [String]) -> [ArtPiece] { Taste.match(room: room, in: art) }

    // MARK: Learning

    func note(_ act: Taste.Act, _ piece: ArtPiece) {
        taste.learn(act, piece)
        if act == .opened || act == .hung || act == .saved { liked[act.rawValue, default: []].insert(piece.id) }
        if let data = try? JSONEncoder().encode(taste) { try? data.write(to: Self.tasteFile, options: .atomic) }
    }

    func toggleSaved(_ piece: ArtPiece) {
        if let at = saved.firstIndex(of: piece.id) {
            saved.remove(at: at)
        } else {
            saved.insert(piece.id, at: 0)
            note(.saved, piece)
        }
        UserDefaults.standard.set(saved, forKey: Self.savedKey)
    }

    func forgetTaste() {
        taste = Taste()
        liked = [:]
        try? FileManager.default.removeItem(at: Self.tasteFile)
    }

    /// When the app is put away: which pieces were liked, without who liked them on record.
    func tellServer() async {
        let body = liked.mapValues { Array($0.prefix(100)) }
        guard Backend.isReady, !body.isEmpty else { return }
        liked = [:]
        _ = try? await Backend.call("POST", "v1/liked", json: body)
    }

    // MARK: Pictures

    enum Failure: LocalizedError {
        case notLoaded
        var errorDescription: String? { "That piece didn’t load. Check your connection and try again." }
    }

    /// The picture to hang. The system keeps files it has loaded before.
    static func image(_ piece: ArtPiece) async throws -> CGImage {
        let (data, response) = try await URLSession.shared.data(from: piece.view)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw Failure.notLoaded }
        return image
    }
}
