import ARKit
import AVFoundation
import RealityKit
import SwiftUI

/// The camera with the pictures on the wall. Tap to hang them, drag to slide them along.
struct WallView: UIViewRepresentable {
    @ObservedObject var hanging: Hanging
    let session: WallSession

    func makeUIView(context: Context) -> ARView {
        session.start()
        return session.view
    }

    func updateUIView(_ view: ARView, context: Context) {
        session.show(hanging)
    }

    static func dismantleUIView(_ view: ARView, coordinator: ()) {
        view.session.pause()
    }
}

/// Runs the camera and keeps the pictures where they were hung.
@MainActor
final class WallSession: NSObject, ObservableObject {
    @Published private(set) var hung = false
    /// What to do now, or what went wrong with the last tap.
    @Published private(set) var words = ""
    @Published private(set) var otherWay: String?
    @Published private(set) var trouble: String?

    let view = ARView(frame: .zero, cameraMode: .ar, automaticallyConfigureSession: false)
    private let guide: WallGuide
    private let room = AnchorEntity(world: SIMD3<Float>(0, 0, 0))
    private let group = Entity()
    private let floor = Entity()
    private let greenLine: ModelEntity
    private var prints: [FramedPicture] = []
    private var plane: WallPlane?
    private var shown = ""
    private var openedAt = Date()
    /// Hanging it again on the same visit is no second win.
    private var counted = false
    private var grab: SIMD3<Float>?

    static var works: Bool { ARWorldTrackingConfiguration.isSupported }

    init(guide: WallGuide? = nil) {
        self.guide = guide ?? StepsWallGuide()
        greenLine = ModelEntity(mesh: .generateBox(size: SIMD3(3, 0.002, 0.008)), materials: [UnlitMaterial(color: .systemGreen)])
        super.init()
        view.session.delegate = self
        view.environment.sceneUnderstanding.options = []
        view.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
        view.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(dragged)))
        greenLine.isEnabled = false
        floor.addChild(greenLine)
        room.addChild(floor)
        room.addChild(group)
        view.scene.addAnchor(room)
        group.isEnabled = false
    }

    func start() {
        trouble = nil
        openedAt = Date()
        // Only to count the answer: the camera asks for itself right after this, and iOS asks once.
        if AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined {
            Task {
                let yes = await AVCaptureDevice.requestAccess(for: .video)
                Track.event(.permissionAnswered, ["permission": "camera", "answer": yes])
            }
        }
        view.session.run(guide.configuration(), options: [.resetTracking, .removeExistingAnchors])
        takeDown()
        PhoneLog.step("camera started", ["laser": WallMath.phoneHasLaser, "way": guide.name])
    }

    func takeDown() {
        group.isEnabled = false
        plane = nil
        hung = false
        sayStep()
    }

    func takeOtherWay() {
        guide.takeOtherWay()
        PhoneLog.step("another way to find the wall", ["way": guide.name])
        takeDown()
    }

    private func sayStep() {
        words = guide.words
        otherWay = guide.otherWay
    }

    func show(_ hanging: Hanging) {
        let product = hanging.product
        let now = hanging.subjects.map { "\($0.id) \($0.focusX) \($0.focusY)" }.joined(separator: ",") + " \(product)"
        guard now != shown else { return }
        shown = now
        while prints.count < hanging.subjects.count {
            let print = FramedPicture()
            prints.append(print)
            group.addChild(print)
        }
        for (at, print) in prints.enumerated() { print.isEnabled = at < hanging.subjects.count }
        for (print, place) in zip(prints, hanging.places) {
            print.show(place.subject.image(for: product.size), inches: product.size.inches(landscape: place.subject.landscape), product: product)
            print.position = SIMD3(Float(place.x), 0, 0)
        }
    }

    @objc private func tapped(_ gesture: UITapGestureRecognizer) {
        guard let frame = view.session.currentFrame else { return }
        if hung {
            // Already up: a tap moves them there.
            if let point = onWall(gesture.location(in: view)) { group.setPosition(point, relativeTo: nil) }
            return
        }
        switch guide.tapped(frame) {
        case .failure(let error):
            words = error.message
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            PhoneLog.step("wall not found", ["way": guide.name, "why": error])
            Track.event(.wallMissed, ["method": TrackFacts.code(guide.name)])
        case .success(let spot):
            plane = spot.plane
            group.setPosition(spot.place, relativeTo: nil)
            group.setOrientation(spot.turn, relativeTo: nil)
            group.isEnabled = true
            greenLine.isEnabled = false
            hung = true
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            let away = spot.plane.distance(from: WallMath.cameraPosition(frame))
            PhoneLog.step("hung", ["way": guide.name, "meters away": String(format: "%.2f", away), "seconds": Int(Date().timeIntervalSince(openedAt)), "pictures": prints.filter(\.isEnabled).count])
            if !counted { Track.win("wall", ["method": TrackFacts.code(guide.name)]) }
            counted = true
        }
    }

    /// Slides along the wall, following the finger from where it was grabbed.
    @objc private func dragged(_ gesture: UIPanGestureRecognizer) {
        guard hung else { return }
        switch gesture.state {
        case .began:
            grab = onWall(gesture.location(in: view)).map { group.position(relativeTo: nil) - $0 }
        case .changed:
            guard let grab, let point = onWall(gesture.location(in: view)) else { return }
            group.setPosition(point + grab, relativeTo: nil)
        default:
            grab = nil
        }
    }

    /// Where a finger points at, on the wall the pictures hang on.
    private func onWall(_ point: CGPoint) -> SIMD3<Float>? {
        guard let plane, let ray = view.ray(through: point) else { return nil }
        guard let hit = plane.hit(by: Ray(origin: ray.origin, direction: ray.direction)), simd_distance(hit, ray.origin) < 15 else { return nil }
        return hit
    }

    /// The wall with the pictures on it, to save or send, or to read the room's colors from.
    func photo() async -> UIImage? {
        await withCheckedContinuation { done in
            view.snapshot(saveToHDR: false) { done.resume(returning: $0) }
        }
    }

    /// The room without the pictures in it.
    func emptyPhoto() async -> UIImage? {
        group.isEnabled = false
        defer { group.isEnabled = hung }
        try? await Task.sleep(for: .seconds(0.1)) // a frame or two without them
        return await photo()
    }

    fileprivate func looked(_ frame: ARFrame) {
        guard !hung else { return }
        guard let spot = guide.line(frame) else {
            greenLine.isEnabled = false
            return
        }
        floor.setPosition(spot.place, relativeTo: nil)
        floor.setOrientation(spot.turn, relativeTo: nil)
        greenLine.isEnabled = true
    }
}

extension WallSession: ARSessionDelegate {
    nonisolated func session(_ session: ARSession, didUpdate frame: ARFrame) {
        // ARKit calls this on the main thread, as no other queue was set.
        MainActor.assumeIsolated { looked(frame) }
    }

    nonisolated func session(_ session: ARSession, didFailWithError error: Error) {
        MainActor.assumeIsolated {
            PhoneLog.fail("camera stopped", error)
            let denied = (error as? ARError)?.code == .cameraUnauthorized
            trouble = denied ? "Arthouse needs the camera to show your wall. Turn it on in Settings." : "The camera stopped. Go back and try again."
        }
    }

    nonisolated func sessionInterruptionEnded(_ session: ARSession) {
        MainActor.assumeIsolated { start() }
    }
}
