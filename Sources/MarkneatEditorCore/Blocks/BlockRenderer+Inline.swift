import MarkneatKit

/// Paragraph and heading text: `InlineContent`'s display text with its spans and origins as semantic attributes
/// (`SemanticAttributes`), and the presentation derived from them. The text matches the content's character for
/// character (an image or a footnote's marker is its `U+FFFC` with an attachment), so a caret offset in the view is an
/// offset in the model.
nonisolated extension BlockRenderer {
    /// A table cell (`showsPlaceholder` false) shows nothing when empty: its line is its cell's break's.
    package static func inlineText(
        _ content: InlineContent,
        kind: LeafKind,
        theme: EditorTheme,
        images: ImageContext? = nil,
        showsPlaceholder: Bool = true
    ) -> NSAttributedString {
        let isEmpty = content.text.isEmpty && showsPlaceholder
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
        applyPresentation(to: result, kind: kind, theme: theme, images: images)
        // An immutable copy, as `RenderedBlock` promises the measurer's threads.
        return NSAttributedString(attributedString: result)
    }

    /// Fonts, colors, and decorations for every run of `text`, from its semantic attributes. Called whole when a block
    /// renders; an edit that changes styles calls it again rather than setting presentation itself. Images draw as
    /// `ImageCell`s, found through `images`, or as their placeholders without it; footnote markers as `FootnoteCell`s.
    package static func applyPresentation(to text: NSMutableAttributedString, kind: LeafKind, theme: EditorTheme, images: ImageContext? = nil) {
        let whole = NSRange(location: 0, length: text.length)
        let base = baseFont(for: kind, theme: theme)
        let style = NSMutableParagraphStyle()
        if case .heading = kind {
            style.lineSpacing = (theme.pointsPerEm * EditorMetrics.headingLineSpacing).rounded()
        } else {
            style.lineSpacing = (theme.pointsPerEm * theme.lineSpacing).rounded()
        }
        for key: NSAttributedString.Key in [.backgroundColor, .strikethroughStyle, .underlineStyle, .attachment, .toolTip, .obliqueness] {
            text.removeAttribute(key, range: whole)
        }
        text.addAttributes([.font: base, .foregroundColor: PlatformColor.labelColor, .paragraphStyle: style], range: whole)
        var fonts = RunPresentation(base: base, images: images)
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
        fonts: inout RunPresentation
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
                text.addAttribute(.backgroundColor, value: PlatformColor.quaternarySystemFill, range: range)
            case .strikethrough:
                text.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: range)
            case .underline:
                text.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: range)
            case .link(let link):
                text.addAttribute(.foregroundColor, value: theme.accent, range: range)
                // Hovered, the text view shows where the link goes.
                text.addAttribute(.toolTip, value: link.destination, range: range)
            case .image(let spec):
                text.addAttribute(.attachment, value: ImageCell.attachment(for: spec, context: fonts.images, font: base), range: range)
            case .footnoteReference(let label):
                let attachment = FootnoteCell.attachment(label: label, font: base, within: textFaces(&fonts), color: theme.accent)
                text.addAttribute(.attachment, value: attachment, range: range)
            case .raw:
                text.addAttribute(.foregroundColor, value: PlatformColor.secondaryLabelColor, range: range)
            case .softBreak, .hardBreak:
                break
            }
        }
        if bold || italic || code {
            let combination = (bold ? 1 : 0) | (italic ? 2 : 0) | (code ? 4 : 0)
            let styled = fonts.variants[combination]
                ?? styledFont(base: code ? monospaced(like: base, theme: theme) : base, bold: bold, italic: italic)
            fonts.variants[combination] = styled
            text.addAttribute(.font, value: styled.font, range: range)
            if styled.isSlanted {
                text.addAttribute(.obliqueness, value: slant, range: range)
            }
        }
    }

    package static func baseFont(for kind: LeafKind, theme: EditorTheme) -> PlatformFont {
        switch kind {
        case .heading(let level, _):
            theme.headingFont(level: level)
        case .tableRow(let row) where row.role == .header:
            theme.boldBodyFont
        default:
            theme.bodyFont
        }
    }

    private static func clamped(_ range: Range<Int>, to length: Int) -> NSRange? {
        let lower = min(max(range.lowerBound, 0), length)
        let upper = min(max(range.upperBound, lower), length)
        return upper > lower ? NSRange(location: lower, length: upper - lower) : nil
    }

    /// The faces a block's text may be in beside a footnote marker: its font, bold, italic, and both, any of which may
    /// make up a line the marker shares. Layout takes a line's height from its text's faces, leaving the marker's own
    /// character out, so the marker fits the lowest of them: measured from the block's font alone, one after italic text
    /// (`*Heading*[^1]`, Baskerville's italic rising less than its roman) made its line taller. Faces rather than the
    /// text beside it, which typing changes without rendering the block again, and whose font a view's storage reads back
    /// as the face an emoji or CJK character falls back to, so the view and the measurer would differ. Code, smaller, is
    /// left out: a marker beside it would barely rise.
    private static func textFaces(_ fonts: inout RunPresentation) -> [PlatformFont] {
        if let faces = fonts.textFaces {
            return faces
        }
        let faces = [fonts.base] + [(true, false), (false, true), (true, true)].map { bold, italic in
            let combination = (bold ? 1 : 0) | (italic ? 2 : 0)
            let styled = fonts.variants[combination] ?? styledFont(base: fonts.base, bold: bold, italic: italic)
            fonts.variants[combination] = styled
            return styled.font
        }
        fonts.textFaces = faces
        return faces
    }

    private static func monospaced(like base: PlatformFont, theme: EditorTheme) -> PlatformFont {
        theme.codeFont(ofSize: (base.pointSize * EditorMetrics.codeScale).rounded())
    }

    /// `base` made bold, italic, or both, keeping its bold (a heading's) and, for an italic, its weight (`atOwnWeight`).
    /// A family without the face asked for (Futura and Didot have no bold italic) gives the one without the italic,
    /// which is slanted instead (`isSlanted`), as browsers slant a face a family lacks: shown upright, the emphasis
    /// wouldn't show at all. One without a bold at all gives its italic for both.
    package static func styledFont(base: PlatformFont, bold: Bool, italic: Bool) -> (font: PlatformFont, isSlanted: Bool) {
        let kept = base.fontDescriptor.symbolicTraits.intersection(.bold)
        let wanted: PlatformFontDescriptor.SymbolicTraits = [bold ? .bold : [], italic ? .italic : []]
        let attempts: [PlatformFontDescriptor.SymbolicTraits] = bold && italic ? [wanted, .bold, .italic] : [wanted]
        for traits in attempts where !traits.isEmpty {
            let symbolic = base.fontDescriptor.symbolicTraits.union(traits)
            let needed = traits.union(kept)
            let own = traits.contains(.bold) ? nil : atOwnWeight(base, symbolic).flatMap { PlatformFont.make($0, size: base.pointSize) }
            // A family descriptor that doesn't resolve still makes a font, of another family (`EditorTheme.family`).
            if let own, own.familyName == base.familyName, own.fontDescriptor.symbolicTraits.isSuperset(of: needed) {
                return (own, italic && !own.fontDescriptor.symbolicTraits.contains(.italic))
            }
            if let traited = base.fontDescriptor.withTraits(symbolic), let font = PlatformFont.make(traited, size: base.pointSize),
               font.fontDescriptor.symbolicTraits.isSuperset(of: needed) {
                return (font, italic && !font.fontDescriptor.symbolicTraits.contains(.italic))
            }
        }
        return (base, italic && !base.fontDescriptor.symbolicTraits.contains(.italic))
    }

    /// `base`'s family at `base`'s weight and width with `symbolic`'s traits: `withSymbolicTraits` keeps no weight the
    /// traits don't name, so a level 3–6 heading's semibold, landing on Helvetica Neue's or Avenir's Medium (not marked
    /// bold), took the regular face's italic, lighter than the heading, though both families have a Medium Italic.
    private static func atOwnWeight(_ base: PlatformFont, _ symbolic: PlatformFontDescriptor.SymbolicTraits) -> PlatformFontDescriptor? {
        let own = base.fontDescriptor.object(forKey: .traits) as? [PlatformFontDescriptor.TraitKey: Any]
        guard let family = base.family, let weight = own?[.weight] else {
            return nil
        }
        // Not the slant: the upright face's would hold the italic off.
        var traits: [PlatformFontDescriptor.TraitKey: Any] = [.symbolic: symbolic.rawValue, .weight: weight]
        traits[.width] = own?[.width]
        return PlatformFontDescriptor(fontAttributes: [.family: family, .traits: traits])
    }

    /// The skew of an italic a family has no face for: about 11 degrees, near a typical italic's.
    private static let slant = 0.2

}

/// What presenting one block's runs shares: its base font and the variants built from it, one per combination of bold,
/// italic, and code, where its images come from, and the faces footnote markers fit. Each span and origin is its own
/// attribute key, so runs are finer than the styles they share, and building a font from a descriptor for every run
/// would cost more than the rest of the block's rendering.
private nonisolated struct RunPresentation {
    let base: PlatformFont
    let images: ImageContext?
    var variants: [Int: (font: PlatformFont, isSlanted: Bool)] = [:]
    /// The base font and its bold, italic, and bold italic variants, once a footnote marker asks for them.
    var textFaces: [PlatformFont]?
}
