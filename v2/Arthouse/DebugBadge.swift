#if DEBUG
import UIKit

/// Debug builds only: the app's version, small at the top of every screen (Alan, 2026-12-24:
/// "in debug mode, moving forward, always show the version number at the top of the phone").
/// It sits in its own window above everything, so sheets, full-screen covers and the camera show
/// it too. The window takes no touches, and the label sits in the gap under the status bar, clear
/// of the controls. The number comes from the app bundle. Release builds don't contain this file's code.
@MainActor
enum DebugBadge {
    private static var window: UIWindow?

    static func show() {
        guard window == nil,
              let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
        let window = PassThroughWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        window.isUserInteractionEnabled = false
        window.backgroundColor = .clear
        window.rootViewController = BadgeController()
        window.isHidden = false
        self.window = window
    }
}

private final class PassThroughWindow: UIWindow {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? { nil }
}

private final class BadgeController: UIViewController {
    private let label = UILabel()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        label.text = " \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?") "
        label.font = .monospacedDigitSystemFont(ofSize: 9, weight: .semibold)
        label.textColor = .white
        label.backgroundColor = UIColor.black.withAlphaComponent(0.55)
        label.layer.cornerRadius = 5
        label.layer.masksToBounds = true
        label.accessibilityIdentifier = "debug-version"
        view.addSubview(label)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        label.sizeToFit()
        let height: CGFloat = 11
        // Just above the bottom edge of the status bar area: under the island, above the navigation bar.
        let y = max(view.safeAreaInsets.top - height - 1, 1)
        label.frame = CGRect(x: (view.bounds.width - label.bounds.width) / 2, y: y, width: label.bounds.width, height: height)
    }

    // Leave the status bar and orientation to the app's own screens.
    override var childForStatusBarStyle: UIViewController? { nil }
    override var prefersStatusBarHidden: Bool { false }
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .portrait }
}
#endif
