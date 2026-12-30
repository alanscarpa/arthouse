import CoreGraphics
import Foundation

/// The colors that fill most of a picture, for "match my room".
enum RoomColors {
    static func main(in image: CGImage, most: Int = 5) -> [String] {
        let side = 48
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = pixels.withUnsafeMutableBytes { bytes -> Bool in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let canvas = CGContext(data: bytes.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                         space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            canvas.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        return drawn ? biggest(pixels, most: most) : []
    }

    /// Puts similar colors in one box and gives the average of the fullest boxes. `pixels` is r, g, b, unused.
    static func biggest(_ pixels: [UInt8], most: Int) -> [String] {
        var boxes: [Int: (count: Int, red: Int, green: Int, blue: Int)] = [:]
        for at in stride(from: 0, to: pixels.count - 3, by: 4) {
            let red = Int(pixels[at]), green = Int(pixels[at + 1]), blue = Int(pixels[at + 2])
            let box = (red >> 6) << 4 | (green >> 6) << 2 | blue >> 6
            var sum = boxes[box] ?? (0, 0, 0, 0)
            sum = (sum.count + 1, sum.red + red, sum.green + green, sum.blue + blue)
            boxes[box] = sum
        }
        return boxes.sorted { $0.value.count == $1.value.count ? $0.key < $1.key : $0.value.count > $1.value.count }.prefix(most).map { _, sum in
            String(format: "#%02x%02x%02x", sum.red / sum.count, sum.green / sum.count, sum.blue / sum.count)
        }
    }
}
