import AppKit
import MarkneatKit

/// Source mode's colors, one per token kind. Temporary attributes carry color only, so a heading is told apart by
/// color, not weight. Every color is dynamic, so light and dark both hold.
public struct SourceTheme {
    public var accent: NSColor

    public init(accent: NSColor) {
        self.accent = accent
    }

    func attributes(for kind: MarkdownLineToken.Kind) -> [NSAttributedString.Key: Any] {
        switch kind {
        case .headingMarker, .emphasisMarker, .quoteMarker, .listMarker, .taskBox, .escape:
            [.foregroundColor: NSColor.tertiaryLabelColor]
        case .heading:
            [.foregroundColor: accent]
        case .code:
            [.foregroundColor: NSColor.systemPurple, .backgroundColor: NSColor.quaternarySystemFill]
        case .fence:
            [.foregroundColor: NSColor.tertiaryLabelColor, .backgroundColor: NSColor.quaternarySystemFill]
        case .codeBlock:
            [.foregroundColor: NSColor.systemPurple, .backgroundColor: NSColor.quaternarySystemFill]
        case .link:
            [.foregroundColor: NSColor.linkColor]
        case .url, .thematicBreak, .frontMatter:
            [.foregroundColor: NSColor.secondaryLabelColor]
        case .html:
            [.foregroundColor: NSColor.systemTeal]
        }
    }
}
