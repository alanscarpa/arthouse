import Foundation

/// How a photo fits a frame, and how sharp it prints. Foundation only, so `v2/tests/run.sh` can check it.
/// The server measures again (functions/photo.js) and has the last word.
enum PhotoFit {
    /// Part of the photo, from 0 to 1, with 0,0 at the top left.
    struct Crop: Equatable {
        var x: Double
        var y: Double
        var width: Double
        var height: Double
    }

    enum Quality: Equatable {
        case great, good, soft, tooSmall
    }

    /// Below this the server doesn't take the order (MIN_DPI in functions/catalog.js).
    static let leastDPI = 85

    static func isLandscape(width: Int, height: Int) -> Bool { width > height }

    /// The biggest part of the photo with the frame's shape. `focus` is where its middle should be,
    /// from 0 to 1; it moves only as far as the photo reaches.
    static func crop(photoWidth: Int, photoHeight: Int, shape: Double, focusX: Double = 0.5, focusY: Double = 0.5) -> Crop {
        guard photoWidth > 0, photoHeight > 0, shape > 0 else { return Crop(x: 0, y: 0, width: 1, height: 1) }
        let photo = Double(photoWidth) / Double(photoHeight)
        var width = 1.0
        var height = 1.0
        if photo > shape { width = shape / photo } else { height = photo / shape }
        func start(_ focus: Double, _ size: Double) -> Double { min(max(focus - size / 2, 0), 1 - size) }
        return Crop(x: start(focusX, width), y: start(focusY, height), width: width, height: height)
    }

    /// Dots per inch on paper, rounded down as the server does.
    static func dpi(photoWidth: Int, photoHeight: Int, crop: Crop, inchesWide: Double, inchesHigh: Double) -> Int {
        guard inchesWide > 0, inchesHigh > 0 else { return 0 }
        return Int(min(Double(photoWidth) * crop.width / inchesWide, Double(photoHeight) * crop.height / inchesHigh))
    }

    static func quality(dpi: Int) -> Quality {
        if dpi >= 200 { return .great }
        if dpi >= 130 { return .good }
        // One dot of room, so a rounding difference can't end in a refusal after someone tapped buy.
        if dpi > leastDPI { return .soft }
        return .tooSmall
    }

    /// The same for a picture our server made (LEAST_LOOK_DPI in functions/photo.js). It enlarges these well up to 18 × 24.
    static func lookQuality(dpi: Int) -> Quality { dpi > 60 ? .good : .tooSmall }

    /// The pixel size to print from: everything the photo has, up to `most` on the long side.
    static func scale(cropPixelsWide: Double, cropPixelsHigh: Double, most: Double) -> Double {
        let long = max(cropPixelsWide, cropPixelsHigh)
        return long > most ? most / long : 1
    }
}
