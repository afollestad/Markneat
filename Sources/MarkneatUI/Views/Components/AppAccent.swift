import MarkneatEditorCore
import SwiftUI

extension EnvironmentValues {
    /// The accent views draw with. In the Mac app it is the system control accent: Markneat's crimson, which the bundle
    /// names through `NSAccentColorName`, unless the user chose another in System Settings, which then wins.
    ///
    /// Read this rather than `Color.accentColor` or `controlAccentColor`, which ignore it: tests run in a process without
    /// Markneat's bundle, where those fall back to the system blue. `appAccent(_:)` is how a test pins the real accent
    /// instead.
    @Entry package var appAccent: PlatformColor = .controlAccentColor
}

extension View {
    /// Sets `appAccent` and the tint controls draw with together, so the two never disagree.
    package func appAccent(_ color: PlatformColor) -> some View {
        environment(\.appAccent, color).tint(Color(platform: color))
    }
}
