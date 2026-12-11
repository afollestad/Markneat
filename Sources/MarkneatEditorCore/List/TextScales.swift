import MarkneatKit

/// The sort of text an item shows, whose lines and characters a theme sizes on their own: body text (paragraphs, list
/// items, table rows) takes the line spacing, headings and code a fixed spacing of their own, and `other` (a divider)
/// has no text to scale.
nonisolated package enum TextRole: Int, Sendable {
    case body, heading, code, other
}

/// How tall a theme's lines run (each with the spacing below it), and how wide its characters, for each `TextRole` (by
/// `rawValue`), against the default theme's at the same text size, which estimates assume (`BlockEstimator`):
/// multiplying heights by them takes an index built or measured in one look to another. And the spacing below each
/// line, in em, which a block's last line goes without (TextKit 1 adds a paragraph's line spacing between its lines).
nonisolated package struct TextScales: Equatable, Sendable {
    package var line: SIMD4<Double>
    package var character: SIMD4<Double>
    package var spacing: SIMD4<Double>

    package static let assumed = TextScales(line: .one, character: .one, spacing: .zero)
}

extension TextScales {
    /// `theme`'s, measured from its fonts and line spacing against the default theme's at its text size.
    package init(_ theme: EditorTheme) {
        let now = TextMetrics(theme)
        let assumed = TextMetrics(EditorTheme(textSize: theme.textSize))
        self.init(line: now.line / assumed.line, character: now.character / assumed.character, spacing: now.spacing / theme.pointsPerEm)
    }
}

/// A theme's line height, spacing below each line, and average character width for each `TextRole`, in points, as
/// TextKit 1 lays its text out (`BlockRenderer`'s paragraph styles).
private nonisolated struct TextMetrics {
    var line = SIMD4<Double>.one
    var spacing = SIMD4<Double>.zero
    var character = SIMD4<Double>.one

    /// Ordinary prose, for an average character's width.
    private static let sample = "The quick brown fox jumps over the lazy dog, then naps by the river until it's dark."

    init(_ theme: EditorTheme) {
        let layout = NSLayoutManager()
        let roles = [
            Role(role: .body, font: theme.bodyFont, spacing: theme.lineSpacing),
            Role(role: .heading, font: theme.headingFont(level: 2), spacing: EditorMetrics.headingLineSpacing),
            Role(role: .code, font: theme.codeFont, spacing: EditorMetrics.codeLineSpacing)
        ]
        for role in roles {
            let lane = role.role.rawValue
            let width = NSAttributedString(string: Self.sample, attributes: [.font: role.font]).size().width
            spacing[lane] = Double((theme.pointsPerEm * role.spacing).rounded())
            line[lane] = max(Double(layout.defaultLineHeight(for: role.font)) + spacing[lane], 1)
            character[lane] = max(Double(width) / Double(Self.sample.count), 0.1)
        }
    }

    /// A text role's font, and the spacing below its lines, in em.
    private struct Role {
        let role: TextRole
        let font: PlatformFont
        let spacing: CGFloat
    }
}
