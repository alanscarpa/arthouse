#if DEBUG
import SwiftUI

/// The switch in the app's settings. Put it there inside `#if DEBUG` too.
struct PremiumTestSwitch: View {
    @Bindable private var test = PremiumTest.shared

    var body: some View {
        Toggle(isOn: $test.isOn) {
            Text("Premium mode")
            Text("Test builds only. Photo looks act as if you just bought a print.")
        }
        .accessibilityIdentifier("premium-test-switch")
    }
}
#endif
