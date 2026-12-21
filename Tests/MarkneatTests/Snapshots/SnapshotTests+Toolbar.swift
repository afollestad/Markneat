import MarkneatUI
import SwiftUI
import Testing

extension SnapshotTests {
    @Test
    @MainActor
    func sourceToggleStates() {
        for (name, isOn, isDisabled) in [("off", false, false), ("on", true, false), ("disabled", false, true)] {
            for colorScheme in [ColorScheme.light, .dark] {
                assertMacSnapshot(
                    // Icon only, as the toolbar shows it.
                    SourceToggle(isOn: isOn) {}.labelStyle(.iconOnly).disabled(isDisabled).padding(8),
                    size: CGSize(width: 48, height: 40),
                    named: "\(name)-\(colorScheme == .dark ? "dark" : "light")",
                    colorScheme: colorScheme
                )
            }
        }
    }
}
