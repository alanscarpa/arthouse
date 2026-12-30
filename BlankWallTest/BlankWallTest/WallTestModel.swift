//
//  WallTestModel.swift
//  Runs the AR session, switches between the methods and measures the result.
//

import ARKit
import SceneKit
import SwiftUI

extension WallMethod {
    var title: String {
        switch self {
        case .laser: return "Laser"
        case .floorLine: return "Floor line"
        case .edgeTouch: return "Phone edge"
        case .knownLength: return "Known length"
        case .threeFeet: return "3 feet"
        case .arkitWall: return "Apple's wall"
        }
    }

    var needsLaser: Bool { self == .laser }
}

/// The two ends of the marks on the wall, aimed at after a print is placed.
private enum AimStep {
    case none
    case knownLengthSecondEnd(first: Ray, normal: SIMD3<Float>)
    case floorSecondSpot(first: SIMD3<Float>)
    case marksFirstEnd
    case marksSecondEnd(first: SIMD3<Float>)
}

@MainActor
final class WallTestModel: NSObject, ObservableObject {

    @Published var method: WallMethod = .floorLine { didSet { methodChanged() } }
    /// Acts like an iPhone without a laser.
    @Published var noLaser = false { didSet { if noLaser != oldValue { restart() } } }
    @Published var twoFloorTaps = false { didSet { step = .none; updatePrompt() } }
    @Published var knownInches = "11"
    @Published var marksInches = "36"
    @Published var tapeInches = ""

    @Published private(set) var prompt = ""
    @Published private(set) var reading = ""
    @Published private(set) var status = ""
    @Published private(set) var runs: [WallRun] = []

    let sceneView = ARSCNView()
    let phoneHasLaser = WallFinder.phoneHasLaser

    static let sizes = [
        PrintSize(widthInches: 12, heightInches: 16),
        PrintSize(widthInches: 24, heightInches: 36)
    ]
    @Published var sizeIndex = 1 { didSet { redrawPrint() } }

    private var wall: Wall?
    private var printCentre: SIMD3<Float>?
    private var printNode: SCNNode?
    private let guideNode = WallTestModel.makeGuide()
    private var step: AimStep = .none
    private var run: WallRun?
    private var startedAt = Date()
    private var taps = 0
    private var lastFloor: Float?
    private var tick = 0

    var hasWall: Bool { wall != nil }
    var isMarking: Bool {
        switch step {
        case .marksFirstEnd, .marksSecondEnd: return true
        default: return false
        }
    }
    var mainButtonTitle: String {
        switch step {
        case .marksFirstEnd: return "First mark"
        case .marksSecondEnd: return "Second mark"
        case .knownLengthSecondEnd: return "Other end"
        case .floorSecondSpot: return "Second spot"
        case .none: return hasWall ? "Move print here" : "Tap to place"
        }
    }
    var methods: [WallMethod] {
        WallMethod.allCases.filter { !$0.needsLaser || (phoneHasLaser && !noLaser) }
    }

    // MARK: - Session

    func start() {
        sceneView.scene = SCNScene()
        sceneView.automaticallyUpdatesLighting = true
        sceneView.session.delegate = self
        sceneView.scene.rootNode.addChildNode(guideNode)
        runs = WallLog.shared.load()
        if phoneHasLaser { method = .laser }
        restart()
    }

    func stop() { sceneView.session.pause() }

    func restart() {
        if noLaser, method.needsLaser { method = .floorLine }
        clearPrint()
        lastFloor = nil
        let configuration = WallFinder.configuration(useLaser: !noLaser)
        sceneView.session.run(configuration, options: [.resetTracking, .removeExistingAnchors])
        WallLog.shared.note("session start, laser readings \(noLaser ? "off" : "on"), phone has laser \(phoneHasLaser)")
    }

    func clearPrint() {
        printNode?.removeFromParentNode()
        printNode = nil
        printCentre = nil
        wall = nil
        run = nil
        step = .none
        taps = 0
        startedAt = Date()
        reading = ""
        updatePrompt()
    }

    private func methodChanged() { clearPrint() }

    // MARK: - The one big button

    func mainButton() {
        guard let frame = sceneView.session.currentFrame else { return }
        taps += 1

        switch step {
        case .marksFirstEnd:
            if let point = aimedPoint(frame) {
                step = .marksSecondEnd(first: point)
                updatePrompt()
            }
            return
        case .marksSecondEnd(let first):
            if let point = aimedPoint(frame) { finishMarks(first, point) }
            return
        default:
            break
        }

        if wall != nil {
            if let point = aimedPoint(frame) {
                printCentre = point
                redrawPrint()
            }
            return
        }

        switch method {
        case .laser:
            place(WallFinder.laserWall(frame), frame: frame, detail: "")

        case .floorLine:
            switch WallFinder.floorLineWall(frame) {
            case .failure(let error): show(error)
            case .success(let found):
                guard twoFloorTaps else {
                    place(.success(found.wall), frame: frame, detail: "1 tap")
                    return
                }
                if case .floorSecondSpot(let first) = step {
                    if let wall = WallFinder.floorLineWall(from: first, to: found.foot, seenFrom: WallFinder.cameraPosition(frame)) {
                        place(.success(wall), frame: frame, detail: "2 taps")
                    } else {
                        prompt = "Pick a spot at least a foot further along."
                    }
                } else {
                    step = .floorSecondSpot(first: found.foot)
                    updatePrompt()
                }
            }

        case .edgeTouch:
            place(WallFinder.edgeTouchWall(frame), frame: frame, detail: "")

        case .knownLength:
            guard let inches = Float(knownInches), inches > 0 else {
                prompt = "Type the real length in inches first."
                return
            }
            if case .knownLengthSecondEnd(let first, let normal) = step {
                let result = WallFinder.knownLengthWall(
                    first, WallFinder.centreRay(frame),
                    length: inches * PrintSize.metresPerInch, normal: normal
                )
                if case .failure = result { step = .none }
                place(result, frame: frame, detail: "\(knownInches) in")
            } else if let normal = WallFinder.facingNormal(frame) {
                step = .knownLengthSecondEnd(first: WallFinder.centreRay(frame), normal: normal)
                updatePrompt()
            }

        case .threeFeet:
            place(WallFinder.assumedDistanceWall(frame), frame: frame, detail: "")

        case .arkitWall:
            switch WallFinder.arkitWall(frame, session: sceneView.session) {
            case .failure(let error): show(error)
            case .success(let found): place(.success(found.wall), frame: frame, detail: found.source)
            }
        }
    }

    private func place(_ result: Result<Wall, WallError>, frame: ARFrame, detail: String) {
        switch result {
        case .failure(let error):
            show(error)
            WallLog.shared.note("\(method.rawValue) failed: \(error)")
        case .success(let found):
            wall = found
            step = .none
            let eye = WallFinder.cameraPosition(frame)
            // Middle of the print 57 inches up, where galleries hang, if the floor is known.
            var centre = eye - found.normal * found.distance(from: eye)
            if let floor = WallFinder.floorHeight(frame) { centre.y = floor + 57 * PrintSize.metresPerInch }
            printCentre = centre
            redrawPrint()

            run = WallRun(
                method: method.rawValue, detail: detail, laserReadingsOn: !noLaser, phoneHasLaser: phoneHasLaser,
                secondsToPlace: Date().timeIntervalSince(startedAt), taps: taps,
                appDistanceAtPlacing: found.distance(from: eye) / PrintSize.metresPerInch
            )
            saveRun()
            updatePrompt()
        }
    }

    private func show(_ error: WallError) {
        prompt = error.message
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
    }

    private func aimedPoint(_ frame: ARFrame) -> SIMD3<Float>? {
        wall?.hit(by: WallFinder.centreRay(frame))
    }

    // MARK: - Measuring against the tape

    /// Two marks on the real wall, a known gap apart. The app measures the gap on its own wall.
    /// If it reads 37 inches for 36, its wall is too far away and a print looks 3% too small.
    func startMarks() {
        guard wall != nil else { return }
        printNode?.isHidden = true
        step = .marksFirstEnd
        updatePrompt()
    }

    private func finishMarks(_ a: SIMD3<Float>, _ b: SIMD3<Float>) {
        step = .none
        printNode?.isHidden = false
        guard let real = Float(marksInches), real > 0 else {
            prompt = "Type the real gap between the marks first."
            return
        }
        let measured = simd_distance(a, b) / PrintSize.metresPerInch
        guard measured > 0 else { return }
        run?.marksRealInches = real
        run?.marksAppInches = measured
        saveRun()
        updatePrompt()
    }

    /// Hold the phone where the tape's reading was taken, then press this.
    func saveTapeDistance() {
        guard let frame = sceneView.session.currentFrame, let wall else { return }
        guard let tape = Float(tapeInches), tape > 0 else {
            prompt = "Type the tape's reading in inches first."
            return
        }
        run?.tapeInches = tape
        run?.appInches = wall.distance(from: WallFinder.cameraPosition(frame)) / PrintSize.metresPerInch
        saveRun()
        updatePrompt()
    }

    private func saveRun() {
        guard let run else { return }
        reading = run.summary
        runs.removeAll { $0.id == run.id }
        runs.append(run)
        WallLog.shared.save(runs)
        WallLog.shared.note(run.summary)
    }

    func deleteRuns() {
        runs = []
        WallLog.shared.save(runs)
    }

    // MARK: - Drawing

    private func redrawPrint() {
        printNode?.removeFromParentNode()
        guard let wall, let printCentre else { return }
        let size = Self.sizes[sizeIndex]
        let box = SCNBox(width: CGFloat(size.widthMetres), height: CGFloat(size.heightMetres), length: 0.02, chamferRadius: 0)
        let front = SCNMaterial()
        front.diffuse.contents = Self.picture(size)
        front.lightingModel = .constant
        let side = SCNMaterial()
        side.diffuse.contents = UIColor.black
        box.materials = [front, side, side, side, side, side]
        let node = SCNNode(geometry: box)
        // Back of the frame on the wall, front 2 cm out, as a real one hangs.
        node.simdTransform = wall.transform(at: printCentre + wall.normal * 0.01)
        sceneView.scene.rootNode.addChildNode(node)
        printNode = node
    }

    /// Black border and a line every inch, so a tape can be held against it on screen.
    private static func picture(_ size: PrintSize) -> UIImage {
        let scale: CGFloat = 40
        let w = CGFloat(size.widthInches) * scale, h = CGFloat(size.heightInches) * scale
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: w, height: h))
            UIColor(white: 0.8, alpha: 1).setFill()
            for x in stride(from: CGFloat(0), to: w, by: scale) { context.fill(CGRect(x: x, y: 0, width: 2, height: h)) }
            for y in stride(from: CGFloat(0), to: h, by: scale) { context.fill(CGRect(x: 0, y: y, width: w, height: 2)) }
            UIColor.black.setStroke()
            context.cgContext.setLineWidth(scale)
            context.cgContext.stroke(CGRect(x: scale / 2, y: scale / 2, width: w - scale, height: h - scale))
            let text = "\(Int(size.widthInches)) x \(Int(size.heightInches))" as NSString
            text.draw(at: CGPoint(x: scale * 2, y: scale * 2), withAttributes: [
                .font: UIFont.boldSystemFont(ofSize: scale * 2.4), .foregroundColor: UIColor.black
            ])
        }
    }

    /// The green line the person lines up with the bottom of the wall: 10 feet long.
    private static func makeGuide() -> SCNNode {
        let box = SCNBox(width: 3, height: 0.002, length: 0.008, chamferRadius: 0)
        let material = SCNMaterial()
        material.diffuse.contents = UIColor.systemGreen
        material.lightingModel = .constant
        box.materials = [material]
        let node = SCNNode(geometry: box)
        node.isHidden = true
        return node
    }

    private func updateGuide(_ frame: ARFrame) {
        guard method == .floorLine, wall == nil, case .success(let found) = WallFinder.floorLineWall(frame) else {
            guideNode.isHidden = true
            return
        }
        guideNode.simdTransform = found.wall.transform(at: found.foot)
        guideNode.isHidden = false
    }

    // MARK: - Words on screen

    private func updatePrompt() {
        switch step {
        case .marksFirstEnd: prompt = "Aim at the first mark on the wall."; return
        case .marksSecondEnd: prompt = "Aim at the second mark."; return
        case .knownLengthSecondEnd: prompt = "Stay put. Aim at the bottom end."; return
        case .floorSecondSpot: prompt = "Now another spot along the bottom of the wall."; return
        case .none: break
        }
        if wall != nil {
            prompt = "Placed. Now check it: marks, or tape distance."
            return
        }
        switch method {
        case .laser: prompt = "Aim at the wall and tap."
        case .floorLine: prompt = "Line up the green line with the bottom of the wall and tap."
        case .edgeTouch: prompt = "Hold the phone flat, screen up. Push its top edge against the wall and tap. Then step back."
        case .knownLength: prompt = "Stand about 3 feet away, square to the wall. Aim at the top end of something you know the length of."
        case .threeFeet: prompt = "Hold the phone 3 feet from the wall, square to it, and tap."
        case .arkitWall: prompt = "Aim at the wall and tap."
        }
    }

    private func updateStatus(_ frame: ARFrame) {
        let floor = WallFinder.floorHeight(frame)
        if floor != nil, lastFloor == nil {
            WallLog.shared.note(String(format: "floor found after %.1f s", Date().timeIntervalSince(startedAt)))
        }
        lastFloor = floor
        let tracking = WallFinder.trackingIsGood(frame) ? "tracking good" : "tracking weak"
        let eye = WallFinder.cameraPosition(frame)
        let height = floor.map { String(format: "phone %.1f in up", (eye.y - $0) / PrintSize.metresPerInch) } ?? "no floor yet"
        var line = "\(tracking) · \(height)"
        if let wall {
            line += String(format: " · wall %.1f in away", wall.distance(from: eye) / PrintSize.metresPerInch)
        }
        if line != status { status = line }
    }
}

// MARK: - ARSessionDelegate

extension WallTestModel: ARSessionDelegate {
    // No delegate queue is set, so ARKit calls these on the main thread.
    nonisolated func session(_ session: ARSession, didUpdate frame: ARFrame) {
        MainActor.assumeIsolated {
            updateGuide(frame)
            tick += 1
            if tick % 10 == 0 { updateStatus(frame) }
        }
    }

    nonisolated func session(_ session: ARSession, didFailWithError error: Error) {
        let reason = error.localizedDescription
        MainActor.assumeIsolated {
            prompt = "The camera stopped: \(reason)"
            WallLog.shared.note("session failed: \(reason)")
        }
    }

    nonisolated func sessionInterruptionEnded(_ session: ARSession) {
        MainActor.assumeIsolated { restart() }
    }
}
