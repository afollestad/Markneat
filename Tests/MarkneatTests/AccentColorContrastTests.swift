import AppKit
import MarkneatSnapshotSupport
import Testing

/// Guards the contrast rules `scripts/lib/accent-from-icon.swift` derives the accent with, so a hand edit to the
/// colorset can't quietly make links or white-on-accent labels unreadable.
struct AccentColorContrastTests {
    /// macOS's `textBackgroundColor` in each appearance.
    private let lightBackground = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
    private let darkBackground = NSColor(srgbRed: 30.0 / 255, green: 30.0 / 255, blue: 30.0 / 255, alpha: 1)
    private let white = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)

    @Test
    func lightAccentReadsOnTheLightBackgroundAndUnderWhiteLabels() {
        let accent = SnapshotAccent.variants.light
        #expect(contrast(accent, lightBackground) >= 4.5)
        #expect(contrast(white, accent) >= 4.5)
    }

    @Test
    func darkAccentReadsOnTheDarkBackgroundAndUnderWhiteLabels() {
        let accent = SnapshotAccent.variants.dark
        #expect(contrast(accent, darkBackground) >= 4.5)
        #expect(contrast(white, accent) >= 3)
    }

    private func contrast(_ first: NSColor, _ second: NSColor) -> Double {
        let lighter = max(luminance(first), luminance(second))
        let darker = min(luminance(first), luminance(second))
        return (lighter + 0.05) / (darker + 0.05)
    }

    private func luminance(_ color: NSColor) -> Double {
        guard let srgb = color.usingColorSpace(.sRGB) else {
            Issue.record("\(color) has no sRGB representation")
            return 0
        }
        func linear(_ channel: CGFloat) -> Double {
            let value = Double(channel)
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(srgb.redComponent) + 0.7152 * linear(srgb.greenComponent) + 0.0722 * linear(srgb.blueComponent)
    }
}
