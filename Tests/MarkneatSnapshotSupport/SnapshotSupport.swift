@_exported @preconcurrency import SnapshotTesting
import SwiftUI
import Testing

/// Default precision parameters applied to every snapshot. `0.99` corresponds to the Delta-E threshold SnapshotTesting
/// documents as "mimics the precision of the human eye". The library's hard default of `1.0`/`1.0` requires a bit-exact
/// decoded-pixel match, which Core Graphics' color-managed PNG decode path does not deliver reliably: tiny per-channel
/// rounding differences survive the encoder round trip on larger, color-rich baselines even when the pixels are
/// sub-visually identical. Both knobs move together: `perceptualPrecision` sets the per-pixel Delta-E tolerance, and
/// `precision` at `0.99` admits up to 1% of pixels crossing it, which is where channel-rounding drift spreads. Override
/// per call site if a test wants stricter or looser matching, but never tighten these shared values: the drift class is
/// not specific to one baseline.
package let defaultPixelPrecision: Float = 0.99
package let defaultPerceptualPrecision: Float = 0.99

/// What a snapshot assertion's `record` takes: every baseline under the snapshot scripts' `record`, else the library's
/// default.
package var snapshotRecordMode: SnapshotTestingConfiguration.Record? {
    ProcessInfo.processInfo.environment["RECORD_SNAPSHOTS"] == "1" ? .all : nil
}

extension View {
    /// The locale, time zone, direction, and appearance every baseline is captured in, with animations off. The Mac's and
    /// iOS's test targets add the accent (`SnapshotAccent.color`), as this library links none of the apps' modules
    /// (`iOS/AGENTS.md`); the watch's tests take their host app's.
    package func snapshotEnvironment(_ colorScheme: ColorScheme) -> some View {
        transaction { $0.animation = nil }
            .environment(\.locale, Locale(identifier: "en_US_POSIX"))
            .environment(\.timeZone, TimeZone(secondsFromGMT: 0) ?? .current)
            .environment(\.layoutDirection, .leftToRight)
            .environment(\.colorScheme, colorScheme)
    }
}

/// The caller's location for a Swift Testing expectation, from the `StaticString` forms SnapshotTesting takes.
package func sourceLocation(fileID: StaticString, filePath: StaticString, line: UInt, column: UInt) -> SourceLocation {
    SourceLocation(
        fileID: String(describing: fileID),
        filePath: String(describing: filePath),
        line: Int(line),
        column: Int(column)
    )
}

/// Markneat's accent as the app bundle has it, read from the asset catalog itself so the crimson is defined in one
/// place. The Mac's tests run in a process without Markneat's compiled assets, so without this every accent renders the
/// system default, or whatever accent the Mac's settings pick.
package enum SnapshotAccent {
    /// The colorset's light and dark sRGB variants.
    package static let variants: (light: SnapshotColor, dark: SnapshotColor) = {
        let colorset = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("../../Resources/Assets.xcassets/AccentColor.colorset/Contents.json")
            .standardizedFileURL
        guard let data = try? Data(contentsOf: colorset),
              let catalog = try? JSONDecoder().decode(ColorSet.self, from: data),
              let light = catalog.colors.first(where: { $0.appearances == nil })?.color.snapshotColor else {
            preconditionFailure("Couldn't read the accent color from \(colorset.path)")
        }
        let dark = catalog.colors.first { $0.appearances?.contains { $0.value == "dark" } == true }?.color.snapshotColor ?? light
        return (light, dark)
    }()

    private struct ColorSet: Decodable {
        let colors: [Entry]
    }

    private struct Entry: Decodable {
        let appearances: [Appearance]?
        let color: Components
    }

    private struct Appearance: Decodable {
        let value: String
    }

    /// `accent-from-icon.sh` writes every variant opaque.
    private struct Components: Decodable {
        let components: [String: String]

        var snapshotColor: SnapshotColor? {
            guard let red = component("red"), let green = component("green"), let blue = component("blue") else {
                return nil
            }
            return .srgb(red: red, green: green, blue: blue)
        }

        private func component(_ name: String) -> CGFloat? {
            components[name].flatMap(Double.init).map { CGFloat($0) }
        }
    }
}
