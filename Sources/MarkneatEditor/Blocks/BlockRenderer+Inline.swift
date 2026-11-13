import AppKit
import MarkneatKit

/// Paragraph and heading text: `InlineContent`'s display text with its spans and origins as semantic attributes
/// (`SemanticAttributes`), and the presentation derived from them. The text matches the content's character for
/// character (an image is its `U+FFFC` with an attachment), so a caret offset in the view is an offset in the model.
nonisolated extension BlockRenderer {
    static func inlineText(_ content: InlineContent, kind: LeafKind, theme: EditorTheme) -> NSAttributedString {
        let isEmpty = content.text.isEmpty
        let result = NSMutableAttributedString(string: isEmpty ? emptyLine : content.text)
        let length = result.length
        if isEmpty {
            result.addAttribute(SemanticAttributes.placeholder, value: true, range: NSRange(location: 0, length: length))
        }
        let units = Array(content.text.utf16)
        for (number, span) in content.spans.enumerated() {
            guard let range = clamped(span.range, to: length) else {
                continue
            }
            result.addAttribute(SemanticAttributes.spanKey(number), value: SpanToken(span.style), range: range)
        }
        let inside = InlineExtractor.spansInside(content.origins.map(\.displayRange), content.spans)
        for (index, origin) in content.origins.enumerated() {
            guard let range = clamped(origin.displayRange, to: length), !isEmpty else {
                continue
            }
            let text = String(decoding: units[range.location..<(range.location + range.length)], as: UTF16.self)
            let token = OriginToken(text: text, source: origin.source, spans: inside[index])
            result.addAttribute(SemanticAttributes.origin, value: token, range: range)
        }
        applyPresentation(to: result, kind: kind, theme: theme)
        // An immutable copy, as `RenderedBlock` promises the measurer's threads.
        return NSAttributedString(attributedString: result)
    }

    /// Fonts, colors, and decorations for every run of `text`, from its semantic attributes. Called whole when a block
    /// renders; an edit that changes styles calls it again rather than setting presentation itself.
    static func applyPresentation(to text: NSMutableAttributedString, kind: LeafKind, theme: EditorTheme) {
        let whole = NSRange(location: 0, length: text.length)
        let base = baseFont(for: kind, theme: theme)
        let style = NSMutableParagraphStyle()
        if case .heading = kind {
            style.lineSpacing = (theme.pointsPerEm * 0.15).rounded()
        } else {
            style.lineSpacing = (theme.pointsPerEm * theme.lineSpacing).rounded()
        }
        for key: NSAttributedString.Key in [.backgroundColor, .strikethroughStyle, .underlineStyle, .attachment, .toolTip] {
            text.removeAttribute(key, range: whole)
        }
        text.addAttributes([.font: base, .foregroundColor: NSColor.labelColor, .paragraphStyle: style], range: whole)
        var fonts = StyledFonts(base: base)
        text.enumerateAttributes(in: whole) { attributes, range, _ in
            let styles = attributes.compactMap { key, value in SemanticAttributes.isSpanKey(key) ? (value as? SpanToken)?.style : nil }
            guard !styles.isEmpty else {
                return
            }
            present(styles, in: range, of: text, theme: theme, fonts: &fonts)
        }
    }

    private static func present(
        _ styles: [InlineStyle],
        in range: NSRange,
        of text: NSMutableAttributedString,
        theme: EditorTheme,
        fonts: inout StyledFonts
    ) {
        let base = fonts.base
        var bold = false
        var italic = false
        var code = false
        for style in styles {
            switch style {
            case .strong:
                bold = true
            case .emphasis:
                italic = true
            case .code:
                code = true
                text.addAttribute(.backgroundColor, value: NSColor.quaternarySystemFill, range: range)
            case .strikethrough:
                text.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: range)
            case .underline:
                text.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: range)
            case .link(let link):
                text.addAttribute(.foregroundColor, value: theme.accent, range: range)
                // Hovered, the text view shows where the link goes.
                text.addAttribute(.toolTip, value: link.destination, range: range)
            case .image(let spec):
                text.addAttribute(.attachment, value: imagePlaceholder(spec, font: base), range: range)
            case .raw:
                text.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: range)
            case .softBreak, .hardBreak:
                break
            }
        }
        if bold || italic || code {
            let combination = (bold ? 1 : 0) | (italic ? 2 : 0) | (code ? 4 : 0)
            let styled = fonts.variants[combination] ?? font(base: code ? monospaced(like: base, theme: theme) : base, bold: bold, italic: italic)
            fonts.variants[combination] = styled
            text.addAttribute(.font, value: styled, range: range)
        }
    }

    static func baseFont(for kind: LeafKind, theme: EditorTheme) -> NSFont {
        if case .heading(let level, _) = kind {
            return theme.headingFont(level: level)
        }
        return theme.bodyFont
    }

    private static func clamped(_ range: Range<Int>, to length: Int) -> NSRange? {
        let lower = min(max(range.lowerBound, 0), length)
        let upper = min(max(range.upperBound, lower), length)
        return upper > lower ? NSRange(location: lower, length: upper - lower) : nil
    }

    private static func monospaced(like base: NSFont, theme: EditorTheme) -> NSFont {
        theme.codeFont(ofSize: (base.pointSize * EditorTheme.codeScale).rounded())
    }

    /// `base` made bold, italic, or both. A family without the pair (Futura has no bold italic) matches its plain face
    /// instead, so that falls back to whichever of the two the family has.
    private static func font(base: NSFont, bold: Bool, italic: Bool) -> NSFont {
        let wanted: NSFontDescriptor.SymbolicTraits = [bold ? .bold : [], italic ? .italic : []]
        let attempts: [NSFontDescriptor.SymbolicTraits] = bold && italic ? [wanted, .bold, .italic] : [wanted]
        for traits in attempts {
            let descriptor = base.fontDescriptor.withSymbolicTraits(base.fontDescriptor.symbolicTraits.union(traits))
            if let font = NSFont(descriptor: descriptor, size: base.pointSize), font.fontDescriptor.symbolicTraits.isSuperset(of: traits) {
                return font
            }
        }
        return base
    }

    /// Images arrive with their own blocks and attachments; until then an image reads as its description, drawn as an
    /// attachment on its one character, so the text still matches the content.
    private static func imagePlaceholder(_ spec: ImageSpec, font: NSFont) -> NSTextAttachment {
        let alt = spec.alt.isEmpty ? (spec.source as NSString).lastPathComponent : spec.alt
        let italic = NSFont(descriptor: font.fontDescriptor.withSymbolicTraits(.italic), size: font.pointSize) ?? font
        let label = "[\(alt)]" as NSString
        let size = label.size(withAttributes: [.font: italic])
        let image = NSImage(size: NSSize(width: ceil(size.width), height: ceil(size.height)), flipped: false) { rect in
            label.draw(in: rect, withAttributes: [.font: italic, .foregroundColor: NSColor.secondaryLabelColor])
            return true
        }
        let attachment = NSTextAttachment()
        attachment.image = image
        attachment.bounds = NSRect(x: 0, y: italic.descender, width: image.size.width, height: image.size.height)
        return attachment
    }
}

/// A block's base font and the variants built from it, one per combination of bold, italic, and code. Each span and
/// origin is its own attribute key, so runs are finer than the styles they share, and building a font from a descriptor
/// for every run would cost more than the rest of the block's rendering.
private nonisolated struct StyledFonts {
    let base: NSFont
    var variants: [Int: NSFont] = [:]
}
