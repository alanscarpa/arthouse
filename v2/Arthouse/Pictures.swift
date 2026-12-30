import CoreGraphics
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// The art's pictures: from the app itself, or from the server and then kept by the system.
@MainActor
enum Pictures {
    enum Failure: LocalizedError {
        case notLoaded
        var errorDescription: String? { "That piece didn’t load. Check your connection and try again." }
    }

    private static let kept: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 120 * 1024 * 1024
        return cache
    }()

    /// At once, if it is here already.
    static func ready(_ place: String) -> UIImage? {
        if let image = kept.object(forKey: place as NSString) { return image }
        guard let url = ArtPiece.address(place), url.isFileURL, let image = UIImage(contentsOfFile: url.path)?.preparingForDisplay() else { return nil }
        keep(image, place)
        return image
    }

    static func load(_ place: String) async throws -> UIImage {
        if let image = ready(place) { return image }
        guard let url = ArtPiece.address(place) else { throw Failure.notLoaded }
        let (data, response) = try await URLSession.shared.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200, let image = await UIImage(data: data)?.byPreparingForDisplay() else { throw Failure.notLoaded }
        keep(image, place)
        return image
    }

    /// Sharp enough to zoom into. Not kept: it is big, and only looked at now and then.
    static func big(_ piece: ArtPiece) async throws -> UIImage {
        guard let place = piece.big, let url = ArtPiece.address(place) else { return try await load(piece.view) }
        let data: Data
        if url.isFileURL {
            data = try await Task.detached { try Data(contentsOf: url) }.value
        } else {
            data = try await URLSession.shared.data(from: url).0
        }
        guard let image = await UIImage(data: data)?.byPreparingForDisplay() else { throw Failure.notLoaded }
        return image
    }

    private static func keep(_ image: UIImage, _ place: String) {
        kept.setObject(image, forKey: place as NSString, cost: Int(image.size.width * image.scale * image.size.height * image.scale * 4))
    }

    /// Ready to hang and to buy.
    static func subject(_ piece: ArtPiece) async throws -> Subject {
        guard let image = try await load(piece.view).cgImage else { throw Failure.notLoaded }
        return Subject(source: .art(piece, image))
    }

    static func subjects(_ pieces: [ArtPiece]) async throws -> [Subject] {
        var out: [Subject] = []
        for piece in pieces { out.append(try await subject(piece)) }
        return out
    }
}

/// A piece of art, in its own shape, with square corners.
struct ArtImage: View {
    let piece: ArtPiece
    var full = false
    /// Fills the space it gets, cut at the edges by whoever draws it.
    var fill = false
    @State private var loaded: (place: String, image: UIImage)?

    var body: some View {
        let place = full ? piece.view : piece.thumb
        ZStack {
            if let image = Pictures.ready(place) ?? (loaded?.place == place ? loaded?.image : nil) {
                Image(uiImage: image).resizable()
            } else {
                Look.field
            }
        }
        .aspectRatio(CGFloat(piece.width) / CGFloat(max(piece.height, 1)), contentMode: fill ? .fill : .fit)
        .task(id: place) {
            guard Pictures.ready(place) == nil, let image = try? await Pictures.load(place) else { return }
            loaded = (place, image)
        }
        .accessibilityLabel(piece.title)
    }
}
