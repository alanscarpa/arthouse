import CoreGraphics
import RealityKit
import UIKit

/// One print on the wall. Its back is at z = 0 and it faces +z, in real meters.
@MainActor
final class FramedPicture: Entity {
    private let photo = ModelEntity()
    private let block = ModelEntity()
    private let shadow = ModelEntity()
    private var sides: [ModelEntity] = []

    required init() {
        super.init()
        sides = (0..<4).map { _ in ModelEntity() }
        for part in [photo, block, shadow] + sides { addChild(part) }
    }

    func show(_ image: CGImage, inches: (width: Double, height: Double), product: Product) {
        let wide = Float(inches.width * Measure.metersPerInch)
        let high = Float(inches.height * Measure.metersPerInch)
        let deep = Float(product.kind.depth)
        let framed = product.kind == .framed
        let edge = framed ? Float(FrameStyle.width) : 0

        photo.model = ModelComponent(mesh: .generatePlane(width: wide, height: high), materials: [Self.paint(image)])
        // In a frame the picture sits a little behind the front. Canvas and paper are the front.
        photo.position = SIMD3(0, 0, framed ? deep * 0.7 : deep + 0.0005)

        // The canvas itself: its sides carry on the picture's edge, so a calm light grey is close enough.
        block.model = product.kind == .canvas
            ? ModelComponent(mesh: .generateBox(size: SIMD3(wide, high, deep), cornerRadius: 0.001), materials: [Self.material(UIColor(white: 0.78, alpha: 1))])
            : nil
        block.position = SIMD3(0, 0, deep / 2)

        for side in sides { side.isEnabled = framed }
        if framed {
            let material = Self.material(product.frame.color)
            let across = MeshResource.generateBox(size: SIMD3(wide + 2 * edge, edge, deep), cornerRadius: 0.0008)
            let upright = MeshResource.generateBox(size: SIMD3(edge, high, deep), cornerRadius: 0.0008)
            let places: [(MeshResource, SIMD3<Float>)] = [
                (across, SIMD3(0, (high + edge) / 2, deep / 2)),
                (across, SIMD3(0, -(high + edge) / 2, deep / 2)),
                (upright, SIMD3((wide + edge) / 2, 0, deep / 2)),
                (upright, SIMD3(-(wide + edge) / 2, 0, deep / 2)),
            ]
            for (side, (mesh, place)) in zip(sides, places) {
                side.model = ModelComponent(mesh: mesh, materials: [material])
                side.position = place
            }
        }

        let spread: Float = 0.05
        let outside = SIMD2(wide + 2 * edge, high + 2 * edge)
        if let soft = Self.softShadow(outside: outside, spread: spread) {
            shadow.model = ModelComponent(mesh: .generatePlane(width: outside.x + 2 * spread, height: outside.y + 2 * spread), materials: [soft])
            shadow.position = SIMD3(0, -0.012, 0.001) // light comes from above
        }
    }

    private static func paint(_ image: CGImage) -> RealityKit.Material {
        var material = UnlitMaterial(color: .gray)
        do {
            let texture = try TextureResource.generate(from: image, options: .init(semantic: .color))
            material.color = .init(tint: UIColor(white: 0.96, alpha: 1), texture: .init(texture))
        } catch {
            PhoneLog.fail("picture not drawn", error)
        }
        return material
    }

    private static func material(_ color: UIColor) -> RealityKit.Material {
        var material = PhysicallyBasedMaterial()
        material.baseColor = .init(tint: color)
        material.roughness = .init(floatLiteral: 0.65)
        material.metallic = .init(floatLiteral: 0)
        return material
    }

    /// A blurred dark patch behind the frame. Without it the picture floats.
    private static func softShadow(outside: SIMD2<Float>, spread: Float) -> RealityKit.Material? {
        let scale = 256 / CGFloat(max(outside.x, outside.y) + 2 * spread)
        let canvas = CGSize(width: CGFloat(outside.x + 2 * spread) * scale, height: CGFloat(outside.y + 2 * spread) * scale)
        let inset = CGFloat(spread) * scale
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let image = UIGraphicsImageRenderer(size: canvas, format: format).image { context in
            // Draw the frame's outline far outside the picture and keep only the shadow it throws in.
            let away = canvas.width * 2
            context.cgContext.setShadow(offset: CGSize(width: away, height: 0), blur: inset * 1.4, color: UIColor.black.withAlphaComponent(0.5).cgColor)
            UIColor.black.setFill()
            context.fill(CGRect(origin: .zero, size: canvas).insetBy(dx: inset, dy: inset).offsetBy(dx: -away, dy: 0))
        }
        guard let drawn = image.cgImage, let texture = try? TextureResource.generate(from: drawn, options: .init(semantic: .color)) else { return nil }
        var material = UnlitMaterial(color: .white)
        material.color = .init(tint: .white, texture: .init(texture))
        material.blending = .transparent(opacity: .init(floatLiteral: 1))
        return material
    }
}

extension FrameStyle {
    var color: UIColor {
        switch self {
        case .black: return UIColor(red: 0.07, green: 0.07, blue: 0.07, alpha: 1)
        case .white: return UIColor(red: 0.93, green: 0.92, blue: 0.90, alpha: 1)
        case .oak: return UIColor(red: 0.76, green: 0.60, blue: 0.42, alpha: 1)
        }
    }
}
