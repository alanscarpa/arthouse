import Foundation

/// Foundation only, so `v2/tests/run.sh` can check it.
enum SetLayout {
    /// The middles of things standing in a row with `gap` between them, around 0.
    static func middles(widths: [Double], gap: Double) -> [Double] {
        let whole = widths.reduce(0, +) + gap * Double(max(widths.count - 1, 0))
        var left = -whole / 2
        return widths.map { width in
            defer { left += width + gap }
            return left + width / 2
        }
    }
}
