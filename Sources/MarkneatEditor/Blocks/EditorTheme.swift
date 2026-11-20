import AppKit
import MarkneatKit

/// How the rendered view looks: the text size and accent everything else derives from, the fonts of body text,
/// headings, and code, the space between lines, and how wide the column runs. Colors are dynamic system colors that
/// resolve at draw time, so one theme serves light and dark alike, and an appearance change never re-measures; a change
/// of anything else here re-renders the blocks on screen and measures them again (`BlockListView.setTheme`), while
/// blocks off screen rescale with the text size, the column's width, and the fonts and line spacing (`TextScales`)
/// until they're measured again.
///
/// Nonisolated, so `BlockRenderer` and `BlockMeasurer` can build and measure text off the main actor.
nonisolated public struct EditorTheme: Sendable, Equatable {
    /// The body text size, in points: one em, the unit every gap and indent is in.
    public let textSize: CGFloat
    public let accent: NSColor
    public let bodyFontChoice: FontChoice
    public let headingFontChoice: FontChoice
    public let codeFontChoice: FontChoice
    /// Space added below each line of body text, in em.
    public let lineSpacing: CGFloat
    /// The column's widest, in points, or `nil` for the window's whole width.
    public let columnWidth: CGFloat?
    /// The fonts, resolved once: finding a named family runs font matching, too slow for the canvas's every draw.
    private let fonts: ResolvedFonts

    public init(
        textSize: CGFloat = 15,
        accent: NSColor = .controlAccentColor,
        bodyFont: FontChoice = .system,
        headingFont: FontChoice = .system,
        codeFont: FontChoice = .system,
        lineSpacing: CGFloat = EditorTheme.defaultLineSpacing,
        columnWidth: CGFloat? = EditorMetrics.readableColumnWidth
    ) {
        self.textSize = textSize
        self.accent = accent
        bodyFontChoice = bodyFont
        headingFontChoice = headingFont
        codeFontChoice = codeFont
        self.lineSpacing = lineSpacing
        self.columnWidth = columnWidth
        let body = Self.font(bodyFont, size: textSize, weight: .regular)
        fonts = ResolvedFonts(
            body: body,
            boldBody: BlockRenderer.styledFont(base: body, bold: true, italic: false).font,
            code: Self.codeFont(codeFont, size: (textSize * Self.codeScale).rounded()),
            headings: Self.headingScales.enumerated().map { level, scale in
                Self.font(headingFont, size: (textSize * scale).rounded(), weight: level < 2 ? .bold : .semibold)
            }
        )
    }

    /// Two themes look alike when what they're made from does, and their fonts resolved to the same faces: a family
    /// installed or removed in between resolves to another.
    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.textSize == rhs.textSize && lhs.accent == rhs.accent && lhs.bodyFontChoice == rhs.bodyFontChoice
            && lhs.headingFontChoice == rhs.headingFontChoice && lhs.codeFontChoice == rhs.codeFontChoice
            && lhs.lineSpacing == rhs.lineSpacing && lhs.columnWidth == rhs.columnWidth && lhs.fonts.faces == rhs.fonts.faces
    }

    /// Whether text lays out in `other` as in this theme, but for its size: in the same faces, the same line spacing.
    func laysOutLike(_ other: EditorTheme) -> Bool {
        lineSpacing == other.lineSpacing && fonts.faces == other.fonts.faces
    }

    /// Line spacing, in em, unless a theme says otherwise; estimates (`BlockEstimator`) assume it.
    public static let defaultLineSpacing = CGFloat(AppSettings.defaultLineSpacing)
    /// Heading sizes, in em, for levels 1 through 6.
    static let headingScales: [CGFloat] = [1.9, 1.5, 1.25, 1.1, 1.0, 0.9]
    /// Code and raw blocks' text size, in em.
    static let codeScale: CGFloat = 0.88

    var pointsPerEm: CGFloat { textSize }

    var bodyFont: NSFont { fonts.body }

    /// A table header's.
    var boldBodyFont: NSFont { fonts.boldBody }

    var codeFont: NSFont { fonts.code }

    func headingFont(level: Int) -> NSFont {
        fonts.headings[min(max(level, 1), fonts.headings.count) - 1]
    }

    /// Code at `size`, in the theme's code font: inline code takes its own text's size.
    func codeFont(ofSize size: CGFloat) -> NSFont {
        Self.codeFont(codeFontChoice, size: size)
    }

    /// `choice` at `size` and `weight`: the family by name when it's installed, the system font when it isn't.
    static func font(_ choice: FontChoice, size: CGFloat, weight: NSFont.Weight) -> NSFont {
        let system = NSFont.systemFont(ofSize: size, weight: weight)
        switch choice {
        case .system:
            return system
        case .newYork:
            return system.fontDescriptor.withDesign(.serif).flatMap { NSFont(descriptor: $0, size: size) } ?? system
        case .family(let name):
            return family(name, size: size, weight: weight) ?? system
        }
    }

    private static func codeFont(_ choice: FontChoice, size: CGFloat) -> NSFont {
        let system = NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
        guard case .family(let name) = choice else {
            return system
        }
        return family(name, size: size, weight: .regular) ?? system
    }

    private static func family(_ name: String, size: CGFloat, weight: NSFont.Weight) -> NSFont? {
        let descriptor = NSFontDescriptor(fontAttributes: [
            .family: name,
            .traits: [NSFontDescriptor.TraitKey.weight: weight.rawValue]
        ])
        // A descriptor for a family that isn't installed still makes a font, of another family.
        guard let font = NSFont(descriptor: descriptor, size: size), font.familyName == name else {
            return nil
        }
        return font
    }
}

/// A theme's fonts. `@unchecked`: an `NSFont` is immutable, and AppKit lets any thread use one.
nonisolated private struct ResolvedFonts: @unchecked Sendable {
    let body: NSFont
    let boldBody: NSFont
    let code: NSFont
    /// Levels 1 through 6.
    let headings: [NSFont]

    /// Each font's face, whatever its size.
    var faces: [String] {
        ([body, boldBody, code] + headings).map(\.fontName)
    }
}
