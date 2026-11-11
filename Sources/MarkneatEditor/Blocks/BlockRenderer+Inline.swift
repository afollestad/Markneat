import AppKit
import MarkneatKit

/// Paragraph and heading text: `InlineContent`'s display text with its spans as presentation. Bold and italic combine
/// into one font per run, so they're gathered first and applied once.
nonisolated extension BlockRenderer {
    static func inlineText(_ content: InlineContent, kind: LeafKind, theme: EditorTheme) -> NSAttributedString {
        let baseFont: NSFont
        let style = NSMutableParagraphStyle()
        if case .heading(let level, _) = kind {
            baseFont = theme.headingFont(level: level)
            style.lineSpacing = (theme.pointsPerEm * 0.15).rounded()
        } else {
            baseFont = theme.bodyFont
            style.lineSpacing = (theme.pointsPerEm * EditorTheme.lineSpacing).rounded()
        }
        let result = NSMutableAttributedString(
            string: content.text.isEmpty ? emptyLine : content.text,
            attributes: [.font: baseFont, .foregroundColor: NSColor.labelColor, .paragraphStyle: style]
        )
        let length = result.length
        var bold = IndexSet()
        var italic = IndexSet()
        var code = IndexSet()
        var images: [(range: NSRange, spec: ImageSpec)] = []
        for span in content.spans {
            let lower = min(max(span.range.lowerBound, 0), length)
            let upper = min(max(span.range.upperBound, lower), length)
            let range = NSRange(location: lower, length: upper - lower)
            switch span.style {
            case .strong:
                bold.insert(integersIn: lower..<upper)
            case .emphasis:
                italic.insert(integersIn: lower..<upper)
            case .code:
                code.insert(integersIn: lower..<upper)
                result.addAttribute(.backgroundColor, value: NSColor.quaternarySystemFill, range: range)
            case .strikethrough:
                result.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: range)
            case .underline:
                result.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: range)
            case .link:
                result.addAttribute(.foregroundColor, value: theme.accent, range: range)
            case .image(let spec):
                images.append((range, spec))
            case .raw:
                result.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: range)
            case .softBreak, .hardBreak:
                break
            }
        }
        applyFonts(to: result, base: baseFont, bold: bold, italic: italic, code: code)
        // Last first, so each replacement leaves the earlier ranges where they were.
        for image in images.reversed() where image.range.length > 0 {
            result.replaceCharacters(in: image.range, with: imagePlaceholder(image.spec, font: baseFont, style: style))
        }
        // An immutable copy, as `RenderedBlock` promises the measurer's threads.
        return NSAttributedString(attributedString: result)
    }

    /// One font per run of the same bold, italic, and code flags.
    private static func applyFonts(
        to text: NSMutableAttributedString,
        base: NSFont,
        bold: IndexSet,
        italic: IndexSet,
        code: IndexSet
    ) {
        guard !(bold.isEmpty && italic.isEmpty && code.isEmpty) else {
            return
        }
        var start = 0
        while start < text.length {
            let flags = (bold.contains(start), italic.contains(start), code.contains(start))
            var end = start + 1
            while end < text.length, (bold.contains(end), italic.contains(end), code.contains(end)) == flags {
                end += 1
            }
            if flags != (false, false, false) {
                let font = font(base: flags.2 ? monospaced(like: base) : base, bold: flags.0, italic: flags.1)
                text.addAttribute(.font, value: font, range: NSRange(location: start, length: end - start))
            }
            start = end
        }
    }

    private static func monospaced(like base: NSFont) -> NSFont {
        .monospacedSystemFont(ofSize: (base.pointSize * EditorTheme.codeScale).rounded(), weight: .regular)
    }

    private static func font(base: NSFont, bold: Bool, italic: Bool) -> NSFont {
        var traits = base.fontDescriptor.symbolicTraits
        if bold {
            traits.insert(.bold)
        }
        if italic {
            traits.insert(.italic)
        }
        return NSFont(descriptor: base.fontDescriptor.withSymbolicTraits(traits), size: base.pointSize) ?? base
    }

    /// Images arrive with their own blocks and attachments; until then an image reads as its description.
    private static func imagePlaceholder(_ spec: ImageSpec, font: NSFont, style: NSParagraphStyle) -> NSAttributedString {
        let alt = spec.alt.isEmpty ? (spec.source as NSString).lastPathComponent : spec.alt
        let italic = NSFont(descriptor: font.fontDescriptor.withSymbolicTraits(.italic), size: font.pointSize) ?? font
        return NSAttributedString(
            string: "[\(alt)]",
            attributes: [.font: italic, .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: style]
        )
    }
}
