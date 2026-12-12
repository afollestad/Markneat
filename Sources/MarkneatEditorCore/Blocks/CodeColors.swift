import MarkneatKit

/// Code's colors: each kind of token `CodeTokenizer` finds in a color of its own (Xcode's default theme's, light and
/// dark), set as the text's own foreground color, which UIKit, having no temporary attributes, draws too.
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

    private static let keyword = PlatformColor.dynamic(light: srgb(0x9B2393), dark: srgb(0xFF7AB2))
    private static let string = PlatformColor.dynamic(light: srgb(0xC41A16), dark: srgb(0xFF8170))
    private static let comment = PlatformColor.dynamic(light: srgb(0x5D6C79), dark: srgb(0x7F8C98))
    private static let number = PlatformColor.dynamic(light: srgb(0x1C00CF), dark: srgb(0xD9C97C))
    private static let attribute = PlatformColor.dynamic(light: srgb(0x815F03), dark: srgb(0xCC9768))
    private static let tag = PlatformColor.dynamic(light: srgb(0x0B4F79), dark: srgb(0x5DD8FF))
    private static let key = PlatformColor.dynamic(light: srgb(0x326D74), dark: srgb(0x67B7A4))

    private static func srgb(_ hex: UInt32) -> PlatformColor {
        .srgb(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255)
    }
}
