import ARKit
import RealityKit

/// A place on a wall. `turn` has x to the right along the wall, y straight up and z out into the room.
struct WallSpot {
    let plane: WallPlane
    let place: SIMD3<Float>

    var turn: simd_quatf {
        let up = SIMD3<Float>(0, 1, 0)
        return simd_quatf(simd_float3x3(simd_cross(up, plane.normal), up, plane.normal))
    }
}

/// Finds the wall together with the person holding the phone. This is the only part of the app that
/// decides where a wall is and how far away, and so how true the size is. The rest asks this
/// protocol, so a better way can replace `StepsWallGuide` without touching another file.
@MainActor
protocol WallGuide: AnyObject {
    /// What the camera session has to run with.
    func configuration() -> ARWorldTrackingConfiguration
    /// What to do now, in one line.
    var words: String { get }
    /// A line to draw on the floor for the person to line up with the wall, if this step has one.
    func line(_ frame: ARFrame) -> WallSpot?
    /// The person says: here.
    func tapped(_ frame: ARFrame) -> Result<WallSpot, WallError>
    /// The button for when this step can't be done here, and what it does.
    var otherWay: String? { get }
    func takeOtherWay()
    /// For the log.
    var name: String { get }
}

/// Pro iPhones read the wall with their laser. On the others the person lines a green line up with the
/// bottom of the wall; if that is hidden, they touch the wall with the phone's edge. Standing three
/// feet away is the last resort, and the least exact.
@MainActor
final class StepsWallGuide: WallGuide {
    enum Step: String { case laser, floorLine, edge, threeFeet }

    private(set) var step: Step
    /// Galleries hang pictures with their middle 57 inches off the floor.
    private let eyeLevel = Float(57 * Measure.metersPerInch)

    init(useLaser: Bool = WallMath.phoneHasLaser) { step = useLaser ? .laser : .floorLine }

    var name: String { step.rawValue }

    func configuration() -> ARWorldTrackingConfiguration {
        let configuration = WallMath.configuration(useLaser: step == .laser)
        configuration.environmentTexturing = .automatic
        return configuration
    }

    var words: String {
        switch step {
        case .laser: return "Aim at your wall and tap."
        case .floorLine: return "Point at the floor. Line the green line up with the bottom of the wall, then tap."
        case .edge: return "Hold the phone flat like a tray, push its top edge against the wall, tap, then step back."
        case .threeFeet: return "Stand 3 feet from the wall, point straight at it and tap."
        }
    }

    var otherWay: String? {
        switch step {
        case .laser: return "Not working?"
        case .floorLine: return "Can’t see the bottom of the wall?"
        case .edge: return "Can’t reach the wall?"
        case .threeFeet: return nil
        }
    }

    func takeOtherWay() {
        switch step {
        case .laser: step = .floorLine
        case .floorLine: step = .edge
        case .edge, .threeFeet: step = .threeFeet
        }
    }

    func line(_ frame: ARFrame) -> WallSpot? {
        guard step == .floorLine, case .success(let found) = WallMath.floorLineWall(frame) else { return nil }
        return WallSpot(plane: found.wall, place: found.foot)
    }

    func tapped(_ frame: ARFrame) -> Result<WallSpot, WallError> {
        switch step {
        case .laser: return WallMath.laserWall(frame).map { spot(on: $0, frame) }
        case .floorLine: return WallMath.floorLineWall(frame).map { spot(on: $0.wall, frame) }
        case .edge: return WallMath.edgeTouchWall(frame).map { spot(on: $0, frame) }
        case .threeFeet: return WallMath.assumedDistanceWall(frame).map { spot(on: $0, frame) }
        }
    }

    /// Straight in front of the person, at eye level if the floor is known, or else as high as the phone.
    private func spot(on plane: WallPlane, _ frame: ARFrame) -> WallSpot {
        let eye = WallMath.cameraPosition(frame)
        var place = eye - plane.normal * plane.distance(from: eye)
        // Aiming at the wall, not at the floor: hang it where they look, left or right.
        if step == .laser, let aimed = plane.hit(by: WallMath.centreRay(frame)) { place.x = aimed.x; place.z = aimed.z }
        if let floor = WallMath.floorHeight(frame) { place.y = floor + eyeLevel }
        return WallSpot(plane: plane, place: place)
    }
}
