import CoreGraphics
import Foundation
import ImageIO
import UIKit
import UniformTypeIdentifiers

/// A photo someone picked. Keeps the original as it came, and a smaller copy to show.
/// Nothing here leaves the phone: only `printFile` is ever sent, and only when an order is placed.
struct Picture: Identifiable {
    enum Failure: LocalizedError {
        case unreadable
        var errorDescription: String? { "That picture could not be opened. Try another one." }
    }

    let id = UUID()
    /// Pixels, the way the photo is meant to be seen.
    let width: Int
    let height: Int
    let shown: CGImage
    /// The name of the look, when this picture was made by our server from someone's photo. It is flat
    /// art, so it may be printed bigger than a photo with as many pixels (LEAST_LOOK_DPI in functions/photo.js).
    var look: String?
    private let original: Data

    /// Slow for big photos; call it off the main thread.
    init(_ data: Data) throws {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let facts = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let wide = facts[kCGImagePropertyPixelWidth] as? Int,
              let high = facts[kCGImagePropertyPixelHeight] as? Int,
              wide > 0, high > 0,
              let small = Picture.draw(source, longSide: 2048) else { throw Failure.unreadable }
        // 5 to 8 are the ways a camera marks a photo as lying on its side.
        let turned = (facts[kCGImagePropertyOrientation] as? UInt32).map { $0 >= 5 && $0 <= 8 } ?? false
        width = turned ? high : wide
        height = turned ? wide : high
        shown = small
        original = data
    }

    private static func draw(_ source: CGImageSource, longSide: Int) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: longSide,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// Part of a picture.
    static func cut(_ image: CGImage, _ crop: PhotoFit.Crop) -> CGImage? {
        let wide = Double(image.width), high = Double(image.height)
        let part = CGRect(x: (crop.x * wide).rounded(), y: (crop.y * high).rounded(),
                          width: max((crop.width * wide).rounded(), 1), height: max((crop.height * high).rounded(), 1))
        return image.cropping(to: part)
    }

    /// The part that shows in the frame, small.
    func framed(_ crop: PhotoFit.Crop) -> CGImage { Picture.cut(shown, crop) ?? shown }

    /// The file that gets printed: the framed part at full size, as an sRGB JPEG drawn from scratch,
    /// so the location and everything else hidden in the original stays behind.
    func printFile(_ crop: PhotoFit.Crop) throws -> Data {
        let wide = Double(width) * crop.width, high = Double(height) * crop.height
        let scale = PhotoFit.scale(cropPixelsWide: wide, cropPixelsHigh: high, most: 7200)
        let longSide = Int((Double(max(width, height)) * scale).rounded(.up))
        guard let source = CGImageSourceCreateWithData(original as CFData, nil),
              let full = Picture.draw(source, longSide: longSide),
              let part = Picture.cut(full, crop),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let canvas = CGContext(data: nil, width: part.width, height: part.height, bitsPerComponent: 8, bytesPerRow: 0,
                                     space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw Failure.unreadable }
        let area = CGRect(x: 0, y: 0, width: part.width, height: part.height)
        canvas.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)) // see-through pictures print on white
        canvas.fill(area)
        canvas.interpolationQuality = .high
        canvas.draw(part, in: area)
        guard let clean = canvas.makeImage() else { throw Failure.unreadable }
        for quality in [0.93, 0.85, 0.7] {
            let out = NSMutableData()
            guard let file = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { break }
            CGImageDestinationAddImage(file, clean, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
            guard CGImageDestinationFinalize(file) else { break }
            if out.length < 19 * 1024 * 1024 { return out as Data } // the server takes 20 MB
        }
        throw Failure.unreadable
    }
}
