import MarkneatKit

/// Source mode's colors, one per token kind. Colors only, never a font, so a heading is told apart by color, not weight,
/// and coloring never changes layout. Every color is dynamic, so light and dark both hold. A fence's code keeps the
/// text's color under its language's token colors (`SourceHighlighter+Code.swift`).
public struct SourceTheme {
    public var accent: PlatformColor

    public init(accent: PlatformColor) {
        self.accent = accent
    }

    /// What isn't a token's, the text view's own text color too.
    package var textColor: PlatformColor {
        .labelColor
    }

    func attributes(for kind: MarkdownLineToken.Kind) -> [NSAttributedString.Key: Any] {
        switch kind {
        case .headingMarker, .emphasisMarker, .quoteMarker, .listMarker, .taskBox, .escape:
            [.foregroundColor: PlatformColor.tertiaryLabelColor]
        case .heading:
            [.foregroundColor: accent]
        case .code:
            [.foregroundColor: PlatformColor.systemPurple, .backgroundColor: PlatformColor.quaternarySystemFill]
        case .fence:
            [.foregroundColor: PlatformColor.tertiaryLabelColor, .backgroundColor: PlatformColor.quaternarySystemFill]
        case .codeBlock:
            [.backgroundColor: PlatformColor.quaternarySystemFill]
        case .link:
            [.foregroundColor: PlatformColor.linkColor]
        case .url, .thematicBreak, .frontMatter:
            [.foregroundColor: PlatformColor.secondaryLabelColor]
        case .html:
            [.foregroundColor: PlatformColor.systemTeal]
        }
    }
}
