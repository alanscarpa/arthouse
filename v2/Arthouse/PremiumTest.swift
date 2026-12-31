#if DEBUG
import Foundation
import Observation

/// Shows the app as if premium was bought, so Alan can test it. Debug builds only: this file isn't
/// in a release build at all. The standard: neural-currents, `skills/app-test-switch/SKILL.md`.
///
/// Only the one place that answers "is premium on?" reads it. It buys nothing, tells no server and
/// is never counted as a purchase.
@Observable
final class PremiumTest {
    static let shared = PremiumTest()

    var isOn = UserDefaults.standard.bool(forKey: "debug.premium") {
        didSet { UserDefaults.standard.set(isOn, forKey: "debug.premium") }
    }

    private init() {}
}
#endif
