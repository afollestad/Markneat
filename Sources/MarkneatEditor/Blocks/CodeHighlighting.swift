import AppKit
import MarkneatEditorCore
import MarkneatKit

/// Code's colors: each kind of token `CodeTokenizer` finds in a color of its own (Xcode's default theme's, light and
/// dark), laid over a block's text as its layout manager's temporary attributes. They never reach the text storage, so
/// measuring, copying, and reading the block back see plain text, and recoloring a block as it's typed in lays nothing
/// out again.
enum CodeHighlighting {
    /// Past this many UTF-16 units (a huge block pasted in whole), a block shows uncolored: it's tokenized again on
    /// every keystroke, on the main actor.
    static let maximumLength = 200_000

    /// Colors `view`'s text as its block's language says (`RenderedBlock.language`), or takes the colors off when it has
    /// none the tokenizer knows. Run whenever the view's text is shown or changes.
    static func highlight(_ view: TextBlockView) {
        guard let layoutManager = view.layoutManager, let storage = view.textStorage else {
            return
        }
        let whole = NSRange(location: 0, length: storage.length)
        layoutManager.removeTemporaryAttribute(.foregroundColor, forCharacterRange: whole)
        guard whole.length > 0, whole.length <= maximumLength, storage.attribute(SemanticAttributes.placeholder, at: 0, effectiveRange: nil) == nil,
              let language = view.rendered?.language.flatMap(CodeTokenizer.language(named:)) else {
            return
        }
        for token in CodeTokenizer.tokens(in: storage.string, language: language) {
            let range = NSIntersectionRange(token.range, whole)
            if range.length > 0 {
                layoutManager.addTemporaryAttribute(.foregroundColor, value: color(for: token.kind), forCharacterRange: range)
            }
        }
    }

    static func color(for kind: CodeTokenKind) -> NSColor {
        switch kind {
        case .keyword:
            keyword
        case .string:
            string
        case .comment:
            comment
        case .number:
            number
        case .attribute:
            attribute
        case .tag:
            tag
        case .key:
            key
        }
    }

    private static let keyword = dynamic("keyword", light: 0x9B2393, dark: 0xFF7AB2)
    private static let string = dynamic("string", light: 0xC41A16, dark: 0xFF8170)
    private static let comment = dynamic("comment", light: 0x5D6C79, dark: 0x7F8C98)
    private static let number = dynamic("number", light: 0x1C00CF, dark: 0xD9C97C)
    private static let attribute = dynamic("attribute", light: 0x815F03, dark: 0xCC9768)
    private static let tag = dynamic("tag", light: 0x0B4F79, dark: 0x5DD8FF)
    private static let key = dynamic("key", light: 0x326D74, dark: 0x67B7A4)

    /// A color that resolves for the appearance it's drawn in, so one highlight serves light and dark. Nonisolated, as
    /// its provider is: AppKit resolves colors on whatever thread draws.
    private nonisolated static func dynamic(_ name: String, light: UInt32, dark: UInt32) -> NSColor {
        NSColor(name: NSColor.Name("markneat.code.\(name)")) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return srgb(isDark ? dark : light)
        }
    }

    private nonisolated static func srgb(_ hex: UInt32) -> NSColor {
        NSColor(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
}
