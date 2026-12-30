import SwiftUI
import UIKit

/// What to show full screen, and which one first.
struct ZoomStart: Identifiable {
    let id = UUID()
    let prints: [OnWall]
    let first: Int
}

/// The whole picture, as big as the screen. Pinch or double tap to zoom, drag to look around, swipe
/// down to close. A set turns over sideways.
struct ZoomScreen: View {
    @Environment(\.dismiss) private var dismiss
    let start: ZoomStart
    @State private var at: Int

    init(start: ZoomStart) {
        self.start = start
        _at = State(initialValue: start.first)
    }

    var body: some View {
        TabView(selection: $at) {
            ForEach(Array(start.prints.enumerated()), id: \.offset) { n, print in
                ZoomPage(print: print) { dismiss() }.ignoresSafeArea().tag(n)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: start.prints.count > 1 ? .automatic : .never))
        .ignoresSafeArea()
        .background(Color.black.ignoresSafeArea())
        .overlay(alignment: .topLeading) {
            Button("Close", systemImage: "xmark") { dismiss() }.labelStyle(.iconOnly).buttonStyle(Pill()).padding(.horizontal, 14).padding(.top, 8)
        }
        .statusBarHidden()
        .trackScreen(.zoom)
        .accessibilityAction(.escape) { dismiss() }
    }
}

private struct ZoomPage: View {
    let print: OnWall
    let close: @MainActor () -> Void
    @State private var sharp: UIImage?

    /// The one from the wall at once, the sharp one as soon as it is here.
    private var image: UIImage? {
        switch print.picture {
        case .art(let piece): return sharp ?? Pictures.ready(piece.view)
        case .ready(let image): return UIImage(cgImage: image)
        }
    }

    var body: some View {
        ZoomArea(image: image, close: close)
            .accessibilityElement()
            .accessibilityLabel(print.name)
            .accessibilityAddTraits(.isImage)
            .accessibilityHint("Swipe down to close")
            .task {
                guard case .art(let piece) = print.picture else { return }
                do { sharp = try await Pictures.big(piece) } catch { PhoneLog.step("sharp picture not loaded", ["error": LogText.reason(error)]) }
            }
    }
}

private struct ZoomArea: UIViewRepresentable {
    let image: UIImage?
    let close: @MainActor () -> Void

    func makeUIView(context: Context) -> ZoomScroll { ZoomScroll() }

    func updateUIView(_ view: ZoomScroll, context: Context) {
        view.close = close
        view.show(image)
    }
}

private final class ZoomScroll: UIScrollView, UIScrollViewDelegate {
    var close: (@MainActor () -> Void)?
    private let picture = UIImageView()
    private let pull = UIPanGestureRecognizer()
    private var fitted = CGSize.zero

    init() {
        super.init(frame: .zero)
        delegate = self
        minimumZoomScale = 1
        maximumZoomScale = 5
        showsVerticalScrollIndicator = false
        showsHorizontalScrollIndicator = false
        contentInsetAdjustmentBehavior = .never
        decelerationRate = .fast
        picture.contentMode = .scaleToFill
        addSubview(picture)
        let twice = UITapGestureRecognizer(target: self, action: #selector(tappedTwice))
        twice.numberOfTapsRequired = 2
        addGestureRecognizer(twice)
        pull.addTarget(self, action: #selector(pulled))
        addGestureRecognizer(pull)
    }

    required init?(coder: NSCoder) { nil }

    /// A sharper copy of the same picture takes its place without moving anything.
    func show(_ image: UIImage?) {
        guard picture.image !== image else { return }
        picture.image = image
        if fitted == .zero { setNeedsLayout() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if let size = picture.image?.size, size.width > 0, size.height > 0, bounds.width > 0, bounds.height > 0 {
            let scale = min(bounds.width / size.width, bounds.height / size.height)
            let fit = CGSize(width: size.width * scale, height: size.height * scale)
            if abs(fit.width - fitted.width) > 1 || abs(fit.height - fitted.height) > 1 {
                fitted = fit
                zoomScale = 1
                picture.bounds = CGRect(origin: .zero, size: fit)
                contentSize = fit
            }
        }
        picture.center = CGPoint(x: max(contentSize.width, bounds.width) / 2, y: max(contentSize.height, bounds.height) / 2)
    }

    private var isZoomed: Bool { zoomScale > 1.01 }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { picture }
    func scrollViewDidZoom(_ scrollView: UIScrollView) { setNeedsLayout() }

    /// Until it is zoomed, a drag belongs to the pages of a set or to closing.
    override func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
        if gesture === pull {
            let speed = pull.velocity(in: self)
            return !isZoomed && speed.y > abs(speed.x)
        }
        if gesture === panGestureRecognizer, !isZoomed { return false }
        return super.gestureRecognizerShouldBegin(gesture)
    }

    @objc private func tappedTwice(_ gesture: UITapGestureRecognizer) {
        let moves = !UIAccessibility.isReduceMotionEnabled
        if isZoomed { return setZoomScale(1, animated: moves) }
        let point = gesture.location(in: picture)
        let part = CGSize(width: bounds.width / 2.5, height: bounds.height / 2.5)
        zoom(to: CGRect(x: point.x - part.width / 2, y: point.y - part.height / 2, width: part.width, height: part.height), animated: moves)
    }

    @objc private func pulled(_ gesture: UIPanGestureRecognizer) {
        let down = max(gesture.translation(in: superview).y, 0)
        switch gesture.state {
        case .changed:
            transform = CGAffineTransform(translationX: 0, y: down)
        case .ended:
            if down > 110 || gesture.velocity(in: superview).y > 900 { close?() } else { settle() }
        case .cancelled, .failed:
            settle()
        default:
            break
        }
    }

    private func settle() {
        UIView.animate(withDuration: UIAccessibility.isReduceMotionEnabled ? 0 : 0.25) { self.transform = .identity }
    }
}
