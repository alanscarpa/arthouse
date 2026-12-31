import CoreGraphics
import SwiftUI

/// A picture someone can hang and buy: their own photo, or a piece of our art.
struct Subject: Identifiable {
    enum Source {
        case photo(Picture)
        case art(ArtPiece, CGImage)
    }

    let id = UUID()
    let source: Source
    /// Which part shows, when the picture's shape isn't the print's. The middle, from 0 to 1.
    var focusX = 0.5
    var focusY = 0.5

    /// Pixels of the picture we have on the phone.
    var pixels: (width: Int, height: Int) {
        switch source {
        case .photo(let picture): return (picture.width, picture.height)
        case .art(_, let image): return (image.width, image.height)
        }
    }

    var landscape: Bool {
        if case .art(let piece, _) = source { return piece.landscape }
        return PhotoFit.isLandscape(width: pixels.width, height: pixels.height)
    }

    var art: ArtPiece? {
        if case .art(let piece, _) = source { return piece }
        return nil
    }

    /// The look it was given, when it is someone's photo made into art.
    var look: String? {
        if case .photo(let picture) = source { return picture.look }
        return nil
    }

    var name: String { art?.title ?? look.map { "Your photo, \($0.lowercased())" } ?? "Your photo" }

    func crop(for size: PrintSize) -> PhotoFit.Crop {
        let (wide, high) = size.inches(landscape: landscape)
        return PhotoFit.crop(photoWidth: pixels.width, photoHeight: pixels.height, shape: wide / high, focusX: focusX, focusY: focusY)
    }

    /// What shows on the wall, small enough to draw.
    func image(for size: PrintSize) -> CGImage {
        switch source {
        case .photo(let picture): return picture.framed(crop(for: size))
        case .art(_, let image): return Picture.cut(image, crop(for: size)) ?? image
        }
    }

    /// Our art only comes in sizes it was made for, so it is always sharp. A photo is measured.
    func quality(at size: PrintSize) -> PhotoFit.Quality {
        if let art { return art.sizes.contains(size.id) ? .great : .tooSmall }
        let (wide, high) = size.inches(landscape: landscape)
        let dpi = PhotoFit.dpi(photoWidth: pixels.width, photoHeight: pixels.height, crop: crop(for: size), inchesWide: wide, inchesHigh: high)
        return look == nil ? PhotoFit.quality(dpi: dpi) : PhotoFit.lookQuality(dpi: dpi)
    }
}

/// What is on the wall right now: one picture, or a few side by side, all printed the same way.
@MainActor
final class Hanging: ObservableObject {
    struct Place: Identifiable {
        let subject: Subject
        let x: Double
        var id: UUID { subject.id }
    }

    static let most = 6 // MOST_ITEMS in functions/orders.js

    @Published private(set) var subjects: [Subject]
    @Published var product: Product

    init(_ subjects: [Subject], product: Product = Product()) {
        self.subjects = subjects
        self.product = product
        if !sizes.contains(product.size), let best = sizes.last(where: { $0.width <= product.size.width }) ?? sizes.first { self.product.size = best }
    }

    var isSet: Bool { subjects.count > 1 }
    /// What it's called in something they send to somebody else, where "your photo" would be the wrong person's.
    var sharedName: String {
        guard !isSet, let one = subjects.first else { return "A set of \(subjects.count)" }
        return one.art?.title ?? one.look ?? "My photo"
    }
    var name: String { isSet ? "Set of \(["zero", "one", "two", "three", "four", "five", "six"][min(subjects.count, 6)])" : subjects.first?.name ?? "" }

    /// Puts another version of the same photo in its place, like a restyled one, before the wall and
    /// the order. Everything after this works on whatever hangs here.
    func swap(_ id: Subject.ID, for picture: Picture) {
        guard let at = subjects.firstIndex(where: { $0.id == id }) else { return }
        subjects[at] = Subject(source: .photo(picture))
        if !sizes.contains(product.size), let best = sizes.last(where: { $0.width <= product.size.width }) ?? sizes.first { product.size = best }
    }

    func add(_ subject: Subject) {
        guard subjects.count < Hanging.most else { return }
        subjects.append(subject)
        if !sizes.contains(product.size), let first = sizes.first { product.size = first }
    }

    func remove(_ subject: Subject) {
        guard subjects.count > 1 else { return }
        subjects.removeAll { $0.id == subject.id }
    }

    func setFocus(_ id: Subject.ID, x: Double, y: Double) {
        guard let at = subjects.firstIndex(where: { $0.id == id }) else { return }
        subjects[at].focusX = min(max(x, 0), 1)
        subjects[at].focusY = min(max(y, 0), 1)
    }

    /// The sizes every picture here can be printed in.
    var sizes: [PrintSize] { PrintSize.all.filter { size in subjects.allSatisfy { $0.quality(at: size) != .tooSmall } } }

    /// The worst of them, for the warning before someone buys.
    func quality(at size: PrintSize) -> PhotoFit.Quality {
        let all = subjects.map { $0.quality(at: size) }
        for level in [PhotoFit.Quality.tooSmall, .soft, .good] where all.contains(level) { return level }
        return .great
    }

    /// Where each picture's middle hangs, in meters from the middle of the group.
    var places: [Place] {
        let widths = subjects.map { subject in
            product.size.inches(landscape: subject.landscape).width * Measure.metersPerInch + (product.kind == .framed ? 2 * FrameStyle.width : 0)
        }
        return zip(subjects, SetLayout.middles(widths: widths, gap: 2 * Measure.metersPerInch)).map { Place(subject: $0, x: $1) }
    }
}
