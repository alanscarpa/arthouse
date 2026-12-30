import Foundation

/// A color the way people see it, so "how far apart" means something (CIE Lab).
struct Lab: Equatable {
    var light: Double
    var a: Double
    var b: Double

    /// 0 for grey, 60 and up for loud.
    var strength: Double { (a * a + b * b).squareRoot() }

    init(light: Double, a: Double, b: Double) {
        self.light = light
        self.a = a
        self.b = b
    }

    /// Each from 0 to 255.
    init(red: Double, green: Double, blue: Double) {
        func line(_ value: Double) -> Double {
            let v = value / 255
            return v > 0.04045 ? pow((v + 0.055) / 1.055, 2.4) : v / 12.92
        }
        func bend(_ v: Double) -> Double { v > 0.008856 ? cbrt(v) : 7.787 * v + 16.0 / 116 }
        let r = line(red), g = line(green), blue = line(blue)
        let x = bend((0.4124 * r + 0.3576 * g + 0.1805 * blue) / 0.95047)
        let y = bend(0.2126 * r + 0.7152 * g + 0.0722 * blue)
        let z = bend((0.0193 * r + 0.1192 * g + 0.9505 * blue) / 1.08883)
        self.init(light: 116 * y - 16, a: 500 * (x - y), b: 200 * (y - z))
    }

    init?(hex: String) {
        guard hex.hasPrefix("#"), hex.count == 7, let number = Int(hex.dropFirst(), radix: 16) else { return nil }
        self.init(red: Double(number >> 16), green: Double((number >> 8) & 255), blue: Double(number & 255))
    }

    func far(_ other: Lab) -> Double {
        let l = light - other.light, x = a - other.a, y = b - other.b
        return (l * l + x * x + y * y).squareRoot()
    }

    static let names: [(name: String, lab: Lab)] = [
        ("red", "#d83a2b"), ("orange", "#f2863a"), ("yellow", "#f4c63d"), ("green", "#3f8a55"), ("blue", "#2f5fc4"),
        ("purple", "#6d4a9e"), ("pink", "#f08bb4"), ("black", "#17151a"), ("white", "#f6f2ea"), ("brown", "#7a5134"),
        ("beige", "#e9dcc4"), ("teal", "#2c7d86"), ("gold", "#e0b04a"), ("navy", "#1c2454"),
    ].compactMap { pair in Lab(hex: pair.1).map { (name: pair.0, lab: $0) } }

    var name: String { Lab.names.min { $0.lab.far(self) < $1.lab.far(self) }?.name ?? "white" }
}

/// The colors of a room: its wall, and the loud things in it.
struct RoomPalette: Codable, Equatable {
    var wall: String
    var accents: [String]

    /// Reads a small picture of a room, `pixels` as r, g, b, unused, top row first. The wall is what
    /// fills most of the top half; the accents are what stands out from it.
    static func read(_ pixels: [UInt8]) -> RoomPalette? {
        let count = pixels.count / 4
        guard count >= 16 else { return nil }
        let colors = (0..<count).map { [Double(pixels[$0 * 4]), Double(pixels[$0 * 4 + 1]), Double(pixels[$0 * 4 + 2])] }
        let labs = colors.map { Lab(red: $0[0], green: $0[1], blue: $0[2]) }

        struct Heap { let lab: Lab; let share: Double; let hex: String }

        /// Sorts pixels into `heaps` groups of similar colors.
        func groups(_ which: [Int], _ heaps: Int) -> [Heap] {
            var middles = (0..<heaps).map { labs[which[Int((Double($0) + 0.5) * Double(which.count) / Double(heaps))]] }
            var home = [Int](repeating: 0, count: which.count)
            for _ in 0..<12 {
                for (at, pixel) in which.enumerated() {
                    var best = 0
                    for next in 1..<heaps where labs[pixel].far(middles[next]) < labs[pixel].far(middles[best]) { best = next }
                    home[at] = best
                }
                for heap in 0..<heaps {
                    let mine = which.indices.filter { home[$0] == heap }.map { labs[which[$0]] }
                    guard !mine.isEmpty else { continue }
                    let n = Double(mine.count)
                    middles[heap] = Lab(light: mine.reduce(0) { $0 + $1.light } / n, a: mine.reduce(0) { $0 + $1.a } / n, b: mine.reduce(0) { $0 + $1.b } / n)
                }
            }
            return (0..<heaps).compactMap { heap in
                let mine = which.indices.filter { home[$0] == heap }.map { colors[which[$0]] }
                guard !mine.isEmpty else { return nil }
                let mean = (0..<3).map { channel in mine.reduce(0) { $0 + $1[channel] } / Double(mine.count) }
                let hex = String(format: "#%02x%02x%02x", Int(mean[0].rounded()), Int(mean[1].rounded()), Int(mean[2].rounded()))
                return Heap(lab: middles[heap], share: Double(mine.count) / Double(which.count), hex: hex)
            }
        }

        guard let wall = groups(Array(0..<(count / 2)), 4).max(by: { $0.share < $1.share }) else { return nil }
        func loud(_ heap: Heap) -> Double { heap.lab.strength * heap.share.squareRoot() }
        let accents = groups(Array(0..<count), 8)
            .filter { $0.share > 0.012 && $0.lab.far(wall.lab) > 22 }
            .sorted { loud($0) > loud($1) }.prefix(4).map(\.hex)
        return RoomPalette(wall: wall.hex, accents: accents.isEmpty ? [wall.hex] : accents)
    }
}
