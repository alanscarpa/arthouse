// Finds a plain wall and says where a picture hangs on it at true size. Worked out on the
// blank-wall-test branch, where the test app and its measurements are; bring changes over from there.
//
// Needs only ARKit and simd, draws nothing and keeps no state. Positions are ARKit's: meters, y up.

import ARKit
import simd

// MARK: - Basic shapes

struct Ray {
    var origin: SIMD3<Float>
    var direction: SIMD3<Float>

    init(origin: SIMD3<Float>, direction: SIMD3<Float>) {
        self.origin = origin
        self.direction = simd_normalize(direction)
    }
}

/// An endless upright wall: every point p where dot(normal, p) == offset.
struct WallPlane {
    /// Level, length 1, points out of the wall towards the person.
    let normal: SIMD3<Float>
    let offset: Float

    /// `normal` is levelled here. Nil if it points straight up or down.
    init?(normal: SIMD3<Float>, through point: SIMD3<Float>) {
        guard let level = WallMath.level(normal) else { return nil }
        self.normal = level
        self.offset = simd_dot(level, point)
    }

    /// Straight-line distance from the wall. Positive on the person's side.
    func distance(from point: SIMD3<Float>) -> Float {
        simd_dot(normal, point) - offset
    }

    /// Where a ray lands on the wall, or nil if it misses.
    func hit(by ray: Ray) -> SIMD3<Float>? {
        let towardsWall = simd_dot(normal, ray.direction)
        guard towardsWall < -0.0001 else { return nil }
        let t = -distance(from: ray.origin) / towardsWall
        guard t > 0 else { return nil }
        return ray.origin + ray.direction * t
    }

    /// Transform for a print at `point`: x runs along the wall, y is up, z points into the room.
    func transform(at point: SIMD3<Float>) -> simd_float4x4 {
        let up = SIMD3<Float>(0, 1, 0)
        let right = simd_cross(up, normal)
        return simd_float4x4(
            SIMD4<Float>(right, 0),
            SIMD4<Float>(up, 0),
            SIMD4<Float>(normal, 0),
            SIMD4<Float>(point, 1)
        )
    }
}

enum WallError: Error {
    case trackingNotReady
    case noLaserData
    case notAWall
    case noFloorYet
    case notOnFloor
    case phoneNotFlat
    case nothingFound

    var message: String {
        switch self {
        case .trackingNotReady: return "Move the phone slowly from side to side."
        case .noLaserData: return "No laser reading here. Stand 2 to 12 feet from the wall."
        case .notAWall: return "That isn't a flat wall. Aim at an empty part."
        case .noFloorYet: return "Point at the floor and move the phone slowly."
        case .notOnFloor: return "Aim lower, where the wall meets the floor."
        case .phoneNotFlat: return "Hold the phone flat, like a tray, with its top edge on the wall."
        case .nothingFound: return "No wall found there."
        }
    }
}

// MARK: - Finding the wall

enum WallMath {

    // MARK: Session

    static var phoneHasLaser: Bool {
        ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth)
    }

    /// `useLaser: false` turns off the depth readings this file uses. ARKit has no public
    /// switch that keeps the laser out of its own tracking, so a Pro phone with this off is
    /// close to, but not the same as, a phone without a laser.
    static func configuration(useLaser: Bool) -> ARWorldTrackingConfiguration {
        let configuration = ARWorldTrackingConfiguration()
        configuration.planeDetection = [.horizontal, .vertical]
        if useLaser {
            if ARWorldTrackingConfiguration.supportsFrameSemantics(.smoothedSceneDepth) {
                configuration.frameSemantics.insert(.smoothedSceneDepth)
            } else if ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) {
                configuration.frameSemantics.insert(.sceneDepth)
            }
        }
        return configuration
    }

    static func trackingIsGood(_ frame: ARFrame) -> Bool {
        if case .normal = frame.camera.trackingState { return true }
        return false
    }

    // MARK: Camera helpers

    static func cameraPosition(_ frame: ARFrame) -> SIMD3<Float> {
        xyz(frame.camera.transform.columns.3)
    }

    /// The ray through the middle of the camera picture, which is the middle of a full-screen AR view.
    static func centreRay(_ frame: ARFrame) -> Ray {
        let camera = frame.camera
        let k = camera.intrinsics
        let u = Float(camera.imageResolution.width) / 2
        let v = Float(camera.imageResolution.height) / 2
        // Camera space: x right, y up, looking down -z. Picture rows run downwards.
        let local = SIMD4<Float>((u - k[2][0]) / k[0][0], -(v - k[2][1]) / k[1][1], -1, 0)
        return Ray(origin: cameraPosition(frame), direction: xyz(camera.transform * local))
    }

    /// Level direction from the wall back to the person, going by where the phone points.
    static func facingNormal(_ frame: ARFrame) -> SIMD3<Float>? {
        let m = frame.camera.transform
        let forward = -xyz(m.columns.2)
        if let flat = level(forward), abs(forward.y) < 0.95 { return -flat }
        // Phone points nearly straight down: use the top of the phone. ARKit's camera x axis
        // runs from the front camera to the bottom of the phone, whatever way it is held.
        return level(xyz(m.columns.0))
    }

    // MARK: 1. Laser (Pro phones): aim at the wall, tap

    static func laserWall(_ frame: ARFrame) -> Result<WallPlane, WallError> {
        guard trackingIsGood(frame) else { return .failure(.trackingNotReady) }
        guard let depth = frame.smoothedSceneDepth ?? frame.sceneDepth else { return .failure(.noLaserData) }
        let points = laserPoints(depth, camera: frame.camera, window: 0.3)
        guard points.count >= 100 else { return .failure(.noLaserData) }
        guard let wall = fitUprightWall(to: points, seenFrom: cameraPosition(frame)) else {
            return .failure(.notAWall)
        }
        return .success(wall)
    }

    /// Laser readings from the middle `window` share of the picture, as world points.
    static func laserPoints(_ depth: ARDepthData, camera: ARCamera, window: Float) -> [SIMD3<Float>] {
        let map = depth.depthMap
        guard CVPixelBufferGetPixelFormatType(map) == kCVPixelFormatType_DepthFloat32 else { return [] }
        CVPixelBufferLockBaseAddress(map, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(map, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(map) else { return [] }

        let width = CVPixelBufferGetWidth(map)
        let height = CVPixelBufferGetHeight(map)
        let rowBytes = CVPixelBufferGetBytesPerRow(map)

        var confidenceBase: UnsafeMutableRawPointer?
        var confidenceRowBytes = 0
        if let confidence = depth.confidenceMap {
            CVPixelBufferLockBaseAddress(confidence, .readOnly)
            confidenceBase = CVPixelBufferGetBaseAddress(confidence)
            confidenceRowBytes = CVPixelBufferGetBytesPerRow(confidence)
        }
        defer {
            if let confidence = depth.confidenceMap {
                CVPixelBufferUnlockBaseAddress(confidence, .readOnly)
            }
        }

        // The camera's lens numbers are for the full picture. Scale them to the depth map.
        let k = camera.intrinsics
        let scaleX = Float(width) / Float(camera.imageResolution.width)
        let scaleY = Float(height) / Float(camera.imageResolution.height)
        let fx = k[0][0] * scaleX, fy = k[1][1] * scaleY
        let cx = k[2][0] * scaleX, cy = k[2][1] * scaleY

        let halfW = Int(Float(width) * window / 2), halfH = Int(Float(height) * window / 2)
        let lowConfidence = UInt8(ARConfidenceLevel.low.rawValue)
        var points: [SIMD3<Float>] = []

        for v in stride(from: height / 2 - halfH, to: height / 2 + halfH, by: 2) {
            let row = base.advanced(by: v * rowBytes).assumingMemoryBound(to: Float32.self)
            for u in stride(from: width / 2 - halfW, to: width / 2 + halfW, by: 2) {
                if let confidenceBase,
                   confidenceBase.load(fromByteOffset: v * confidenceRowBytes + u, as: UInt8.self) <= lowConfidence {
                    continue
                }
                let z = row[u]
                guard z.isFinite, z > 0.3, z < 5 else { continue }
                let local = SIMD4<Float>(
                    (Float(u) + 0.5 - cx) / fx * z,
                    -(Float(v) + 0.5 - cy) / fy * z,
                    -z,
                    1
                )
                points.append(xyz(camera.transform * local))
            }
        }
        return points
    }

    /// Best upright plane through the points, ignoring strays. Nil if they aren't on one wall.
    static func fitUprightWall(to points: [SIMD3<Float>], seenFrom viewer: SIMD3<Float>) -> WallPlane? {
        var kept = points
        var result: WallPlane?
        for _ in 0..<3 {
            guard kept.count >= 50 else { return nil }
            let mean = kept.reduce(SIMD3<Float>(repeating: 0), +) / Float(kept.count)
            var sxx: Float = 0, szz: Float = 0, sxz: Float = 0
            for p in kept {
                let d = p - mean
                sxx += d.x * d.x
                szz += d.z * d.z
                sxz += d.x * d.z
            }
            // Seen from above, an upright wall is a line. This is the angle of that line.
            let angle = 0.5 * atan2(2 * sxz, sxx - szz)
            var normal = SIMD3<Float>(-sin(angle), 0, cos(angle))
            if simd_dot(normal, viewer - mean) < 0 { normal = -normal }
            guard let wall = WallPlane(normal: normal, through: mean) else { return nil }

            let squares = kept.reduce(Float(0)) { $0 + wall.distance(from: $1) * wall.distance(from: $1) }
            let spread = (squares / Float(kept.count)).squareRoot()
            result = spread < 0.02 ? wall : nil
            let limit = max(0.01, spread * 2)
            kept = kept.filter { abs(wall.distance(from: $0)) < limit }
        }
        // Most of the readings have to agree, or this is a corner, a shelf or the floor.
        guard kept.count * 2 > points.count else { return nil }
        return result
    }

    // MARK: 2. Floor line (every phone): line up with the bottom of the wall, tap

    /// Height of the floor in world space, once ARKit has found it.
    static func floorHeight(_ frame: ARFrame) -> Float? {
        let eye = cameraPosition(frame).y
        let level = frame.anchors.compactMap { anchor -> (y: Float, area: Float, isFloor: Bool)? in
            guard let plane = anchor as? ARPlaneAnchor, plane.alignment == .horizontal else { return nil }
            let y = (plane.transform * SIMD4<Float>(plane.center, 1)).y
            var isFloor = false
            if ARPlaneAnchor.isClassificationSupported, case .floor = plane.classification { isFloor = true }
            return (y, plane.planeExtent.width * plane.planeExtent.height, isFloor)
        }
        let labelled = level.filter { $0.isFloor && eye - $0.y > 0.4 && eye - $0.y < 2.5 }
        if let floor = labelled.max(by: { $0.area < $1.area }) { return floor.y }
        // Not labelled yet: take the lowest surface, but nothing as high as a table.
        let low = level.filter { $0.area > 0.2 && eye - $0.y > 1.0 && eye - $0.y < 2.5 }
        return low.min(by: { $0.y < $1.y })?.y
    }

    /// Where the middle of the screen meets the floor.
    static func floorPoint(_ frame: ARFrame, floor: Float) -> SIMD3<Float>? {
        let ray = centreRay(frame)
        guard ray.direction.y < -0.05 else { return nil }
        let t = (floor - ray.origin.y) / ray.direction.y
        let point = ray.origin + ray.direction * t
        let across = simd_length(SIMD2<Float>(point.x - ray.origin.x, point.z - ray.origin.z))
        return across > 0.3 && across < 8 ? point : nil
    }

    /// One tap. Draw a line on the floor at the returned wall's foot, let the person line it up
    /// with the bottom of the real wall by moving and turning the phone, then take the wall.
    /// Lining it up fixes the angle as well as the distance.
    static func floorLineWall(_ frame: ARFrame) -> Result<(wall: WallPlane, foot: SIMD3<Float>), WallError> {
        guard trackingIsGood(frame) else { return .failure(.trackingNotReady) }
        guard let floor = floorHeight(frame) else { return .failure(.noFloorYet) }
        guard let foot = floorPoint(frame, floor: floor) else { return .failure(.notOnFloor) }
        guard let normal = facingNormal(frame), let wall = WallPlane(normal: normal, through: foot) else {
            return .failure(.nothingFound)
        }
        return .success((wall, foot))
    }

    // MARK: 3. Phone edge on the wall (every phone, floor line hidden)

    /// Phone held flat like a tray, screen up, top edge pushed against the wall. The camera then
    /// looks at the floor, so it isn't covered. Tap, step back, and ARKit carries the wall along.
    /// - Parameter lensToTopEdge: metres from the back camera to the outside of the case's top edge.
    static func edgeTouchWall(_ frame: ARFrame, lensToTopEdge: Float = 0.03) -> Result<WallPlane, WallError> {
        guard trackingIsGood(frame) else { return .failure(.trackingNotReady) }
        // From the top of the phone to the bottom, so straight out of the wall.
        let outOfWall = xyz(frame.camera.transform.columns.0)
        let screenUp = xyz(frame.camera.transform.columns.2)
        guard abs(outOfWall.y) < 0.35, screenUp.y > 0.8, let normal = level(outOfWall) else {
            return .failure(.phoneNotFlat)
        }
        let touch = cameraPosition(frame) - normal * lensToTopEdge
        guard let wall = WallPlane(normal: normal, through: touch) else { return .failure(.nothingFound) }
        return .success(wall)
    }

    // MARK: 4. Last resort: stand a set distance away

    static func assumedDistanceWall(_ frame: ARFrame, metres: Float = 0.9144) -> Result<WallPlane, WallError> {
        guard let normal = facingNormal(frame),
              let wall = WallPlane(normal: normal, through: cameraPosition(frame) - normal * metres)
        else { return .failure(.nothingFound) }
        return .success(wall)
    }

    // MARK: Small maths

    static func xyz(_ v: SIMD4<Float>) -> SIMD3<Float> { SIMD3<Float>(v.x, v.y, v.z) }

    /// The same direction with the up-and-down part taken out, length 1.
    static func level(_ v: SIMD3<Float>) -> SIMD3<Float>? {
        let flat = SIMD3<Float>(v.x, 0, v.z)
        let length = simd_length(flat)
        return length > 0.05 ? flat / length : nil
    }
}
