import AppKit

/// How the rendered view looks: the text size and accent everything else derives from. Colors are dynamic system colors
/// that resolve at draw time, so one theme serves light and dark alike, and an appearance change never re-measures.
///
/// Nonisolated, so `BlockRenderer` and `BlockMeasurer` can build and measure text off the main actor.
nonisolated public struct EditorTheme: Sendable, Equatable {
    /// The body text size, in points: one em, the unit every gap and indent is in.
    public var textSize: CGFloat
    public var accent: NSColor

    public init(textSize: CGFloat = 15, accent: NSColor = .controlAccentColor) {
        self.textSize = textSize
        self.accent = accent
    }

    /// Line spacing, in em, added below each line of body text.
    static let lineSpacing: CGFloat = 0.3
    /// Heading sizes, in em, for levels 1 through 6.
    static let headingScales: [CGFloat] = [1.9, 1.5, 1.25, 1.1, 1.0, 0.9]
    /// Code and raw blocks' text size, in em.
    static let codeScale: CGFloat = 0.88

    var pointsPerEm: CGFloat { textSize }

    var bodyFont: NSFont {
        .systemFont(ofSize: textSize)
    }

    var codeFont: NSFont {
        .monospacedSystemFont(ofSize: (textSize * Self.codeScale).rounded(), weight: .regular)
    }

    func headingFont(level: Int) -> NSFont {
        let scale = Self.headingScales[min(max(level, 1), Self.headingScales.count) - 1]
        return .systemFont(ofSize: (textSize * scale).rounded(), weight: level <= 2 ? .bold : .semibold)
    }

}
