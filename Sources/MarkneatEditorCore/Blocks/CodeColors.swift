import MarkneatKit

/// Code's colors: each kind of token `CodeTokenizer` finds in a color of its own (`CodePalette`), set as the text's own
/// foreground color, which UIKit, having no temporary attributes, draws too.
nonisolated package enum CodeColors {
    /// Past this many UTF-16 units (a huge block pasted in whole), a block shows uncolored: it's tokenized again on
    /// every keystroke, on the main actor.
    package static let maximumLength = 200_000

    /// Code's color where no token is: on a panel (code, front matter) the text's, otherwise (an HTML block's source)
    /// dimmer.
    package static func base(panel: Bool) -> PlatformColor {
        panel ? .labelColor : .secondaryLabelColor
    }

    /// Colors `text` as `language` reads (`CodeTokenizer.language(named:)`), `base` where no token is. Only runs whose
    /// color changes are set, so a keystroke in a long block lays out again only the lines it recolored.
    package static func apply(to text: NSMutableAttributedString, language: String?, base: PlatformColor) {
        let whole = NSRange(location: 0, length: text.length)
        guard whole.length > 0, text.attribute(SemanticAttributes.placeholder, at: 0, effectiveRange: nil) == nil else {
            return
        }
        let tokens = whole.length <= maximumLength
            ? language.flatMap(CodeTokenizer.language(named:)).map { CodeTokenizer.tokens(in: text.string, language: $0) } ?? []
            : []
        text.beginEditing()
        var location = 0
        for token in tokens {
            let range = NSIntersectionRange(token.range, whole)
            guard range.length > 0, range.location >= location else {
                continue
            }
            set(base, over: NSRange(location: location, length: range.location - location), in: text)
            set(color(for: token.kind), over: range, in: text)
            location = NSMaxRange(range)
        }
        set(base, over: NSRange(location: location, length: whole.length - location), in: text)
        text.endEditing()
    }

    package static func color(for kind: CodeTokenKind) -> PlatformColor {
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

    private static func set(_ color: PlatformColor, over range: NSRange, in text: NSMutableAttributedString) {
        guard range.length > 0 else {
            return
        }
        var run = NSRange()
        let current = text.attribute(.foregroundColor, at: range.location, longestEffectiveRange: &run, in: range)
        if NSMaxRange(run) < NSMaxRange(range) || (current as? PlatformColor)?.isEqual(color) != true {
            text.addAttribute(.foregroundColor, value: color, range: range)
        }
    }

    private static let keyword = palette(.keyword)
    private static let string = palette(.string)
    private static let comment = palette(.comment)
    private static let number = palette(.number)
    private static let attribute = palette(.attribute)
    private static let tag = palette(.tag)
    private static let key = palette(.key)

    private static func palette(_ kind: CodeTokenKind) -> PlatformColor {
        let (light, dark) = CodePalette.colors(for: kind)
        return .dynamic(light: srgb(light), dark: srgb(dark))
    }

    private static func srgb(_ hex: UInt32) -> PlatformColor {
        .srgb(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255)
    }
}
