import CoreGraphics
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// The room the art is shown in: one of ours, or their own.
struct Room: Codable, Equatable {
    enum Kind: String, Codable, CaseIterable { case dorm, living, kitchen, own }

    let kind: Kind
    let palette: RoomPalette

    static let dorm = Room(kind: .dorm, palette: RoomPalette(wall: "#ecebe9", accents: ["#ffd23f", "#ff4f8b", "#2f55d4", "#1fa37a"]))
    static let living = Room(kind: .living, palette: RoomPalette(wall: "#efede8", accents: ["#3a69be", "#f1d687", "#c3644e", "#eabed3"]))
    static let kitchen = Room(kind: .kitchen, palette: RoomPalette(wall: "#f1ccb4", accents: ["#408661", "#f2c21d", "#2f55d4"]))
    static let ours = [dorm, living, kitchen]

    var name: String {
        switch kind {
        case .dorm: return "Dorm"
        case .living: return "First apartment"
        case .kitchen: return "Living room" // stored as "kitchen", its first name
        case .own: return "Your room"
        }
    }

    /// The name of the row with art that suits it.
    var row: String {
        switch kind {
        case .dorm: return "Looks good over that desk"
        case .living: return "Looks good with that couch"
        case .kitchen: return "Good in the living room"
        case .own: return "Matches your room"
        }
    }

    /// Ours are drawn to scale: 390 points wide is 48.75 inches, so 8 points to the inch, and the
    /// middle of the art hangs 430 points from the top.
    static let pointsPerInch = 8.0
    static let drawnWidth = 390.0
    static let drawnHeight = 1000.0
    static let artAt = 430.0
}

/// Their own room's photo. Shrunk, without its location, and only on this phone.
enum RoomPicture {
    private static var file: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("room.jpg")
    }

    /// Read once, then kept: a wall is drawn again on every swipe.
    @MainActor private static var kept: UIImage?
    @MainActor static var image: UIImage? {
        if kept == nil { kept = UIImage(contentsOfFile: file.path)?.preparingForDisplay() }
        return kept
    }

    @MainActor static func keep(_ photo: CGImage) {
        let scale = min(1, 1600 / Double(max(photo.width, photo.height)))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: Double(photo.width) * scale, height: Double(photo.height) * scale)
        let small = UIGraphicsImageRenderer(size: size, format: format).image { _ in UIImage(cgImage: photo).draw(in: CGRect(origin: .zero, size: size)) }
        kept = small
        try? small.jpegData(compressionQuality: 0.85)?.write(to: file, options: .atomic)
    }

    static func palette(_ photo: CGImage) -> RoomPalette? {
        let side = 40
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = pixels.withUnsafeMutableBytes { bytes -> Bool in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let canvas = CGContext(data: bytes.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                         space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            canvas.interpolationQuality = .medium
            canvas.draw(photo, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        return drawn ? RoomPalette.read(pixels) : nil
    }
}
