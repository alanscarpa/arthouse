import Foundation

/// What the app previews. The same kinds, sizes and frames as functions/catalog.js, with the same ids.
/// Prices are not here: they come from the server.
struct PrintSize: Identifiable, Hashable {
    let id: String
    /// Inches, standing up.
    let width: Double
    let height: Double

    var name: String { "\(Int(width)) × \(Int(height))" }

    static let all = [
        PrintSize(id: "8x10", width: 8, height: 10),
        PrintSize(id: "11x14", width: 11, height: 14),
        PrintSize(id: "12x16", width: 12, height: 16),
        PrintSize(id: "16x20", width: 16, height: 20),
        PrintSize(id: "18x24", width: 18, height: 24),
        PrintSize(id: "24x36", width: 24, height: 36),
    ]

    static func with(id: String) -> PrintSize? { all.first { $0.id == id } }

    func inches(landscape: Bool) -> (width: Double, height: Double) {
        landscape ? (height, width) : (width, height)
    }
}

enum PrintKind: String, CaseIterable, Identifiable {
    case poster, canvas, framed

    var id: String { rawValue }
    var name: String {
        switch self {
        case .poster: return "Poster"
        case .canvas: return "Canvas"
        case .framed: return "Framed"
        }
    }

    /// How far the front stands out from the wall, in meters: paper, 3/4 inch of canvas, 7/8 inch of frame.
    var depth: Double {
        switch self {
        case .poster: return 0.001
        case .canvas: return 0.75 * Measure.metersPerInch
        case .framed: return 0.875 * Measure.metersPerInch
        }
    }
}

enum FrameStyle: String, CaseIterable, Identifiable {
    case black, white, oak

    var id: String { rawValue }
    var name: String { rawValue.capitalized }

    /// The real frames are 7/8 inch wide.
    static let width = 0.875 * Measure.metersPerInch
}

/// One way to print a picture. `frame` counts only when it is framed, but is remembered.
struct Product: Hashable {
    var kind = PrintKind.poster
    var size = PrintSize.all[2]
    var frame = FrameStyle.black

    /// The server's name for its price.
    var priceKey: String { "\(kind.id):\(size.id)" }
    var words: String {
        kind == .framed ? "\(size.name) in, framed in \(frame.rawValue)" : "\(size.name) in \(kind.rawValue)"
    }
}

enum Measure {
    static let metersPerInch = 0.0254
}
