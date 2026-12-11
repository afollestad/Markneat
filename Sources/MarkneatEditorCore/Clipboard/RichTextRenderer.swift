import MarkneatKit

/// A copy as rich text, for apps that paste it (TextEdit, Mail, Pages): each block as the view renders it
/// (`BlockRenderer`), indented as deep as its containers, with list markers before items, links as links, images as
/// their alternative text, and footnotes as paper shows them (`MarkdownDocument.gatheringFootnotes`): each marker its
/// note's number, small and raised, and the notes a numbered list after the text.
///
/// Colors are left out: the view's are system colors that resolve to the appearance at hand, so dark mode's would paste
/// as white text.
nonisolated package enum RichTextRenderer {
    /// `sources` gives the notes `document` names but doesn't hold (`DocumentFragment.footnoteSources()`).
    package static func rtf(of document: MarkdownDocument, footnotes sources: [String: String] = [:], theme: EditorTheme) -> Data? {
        // A note nothing in the copy names is kept: a copy of a note alone still pastes it.
        let (document, rule) = document.gatheringFootnotes(keepingUnreferenced: true, sources: sources)
        let text = NSMutableAttributedString()
        var previous: Leaf?
        for (index, leaf) in document.leaves.enumerated() {
            defer { previous = leaf }
            switch leaf.kind {
            case .frontMatter:
                continue
            // Unless an edit left it not reading as one, which the file reads as a paragraph of its text.
            case .raw(.referenceDefinition)
                where MarkdownDocument.paragraphText(ofUnreadDefinition: leaf.kind, content: document.content(at: index)) == nil:
                continue
            case .tableRow(let row) where row.role == .delimiter:
                continue
            // As the header a copy of a table's later rows is given, to read as a table (`MarkdownDocument.completingTables`).
            case .tableRow(let row) where row.role == .header && Self.isBlank(document.content(at: index)):
                continue
            // The notes' rule parts them from the text, and a copy of notes alone has none.
            case .thematicBreak where leaf.id == rule && text.length == 0:
                continue
            default:
                break
            }
            let rendered = BlockRenderer.render(leaf, segment: 0, segments: 1, in: document, theme: theme)
            let block = NSMutableAttributedString(attributedString: rendered.text)
            plain(block)
            let markers = markers(of: leaf, after: previous)
            if !markers.isEmpty {
                // In the text's face, as the view draws a marker, whatever the block starts with: a link, a title in italics.
                var attributes: [NSAttributedString.Key: Any] = [.font: theme.bodyFont]
                attributes[.paragraphStyle] = block.length > 0 ? block.attribute(.paragraphStyle, at: 0, effectiveRange: nil) : nil
                block.insert(NSAttributedString(string: markers.joined(separator: " ") + " ", attributes: attributes), at: 0)
            }
            indent(block, by: CGFloat(leaf.containers.depth) * theme.pointsPerEm * 1.5)
            if text.length > 0 {
                text.append(NSAttributedString(string: "\n"))
            }
            text.append(block)
        }
        return text.rtf(from: NSRange(location: 0, length: text.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
    }

    /// Whether a table row's cells hold no text.
    private static func isBlank(_ row: LeafContent) -> Bool {
        guard case .cells(let cells) = row else {
            return false
        }
        return cells.allSatisfy(\.text.isEmpty)
    }

    /// `block` without colors, the empty block's placeholder, image characters (their alternative text instead), or
    /// footnote markers' (their labels, small and raised as their cells draw them), and with each link span a link.
    private static func plain(_ block: NSMutableAttributedString) {
        let whole = NSRange(location: 0, length: block.length)
        block.removeAttribute(.foregroundColor, range: whole)
        block.removeAttribute(.backgroundColor, range: whole)
        var replacements: [Replacement] = []
        block.enumerateAttributes(in: whole, options: .reverse) { attributes, range, _ in
            if attributes[SemanticAttributes.placeholder] != nil {
                replacements.append(Replacement(range: range, text: ""))
                return
            }
            for (key, value) in attributes where SemanticAttributes.isSpanKey(key) {
                guard let token = value as? SpanToken else {
                    continue
                }
                if case .link(let link) = token.style, let url = URL(string: link.destination) {
                    block.addAttribute(.link, value: url, range: range)
                } else if case .image(let image) = token.style {
                    replacements.append(Replacement(range: range, text: image.alt))
                } else if case .footnoteReference(let label) = token.style {
                    replacements.append(Replacement(range: range, text: label, rise: FootnoteCell.at(range.location, in: block)?.rise ?? 0))
                }
            }
        }
        for replacement in replacements.sorted(by: { $0.range.location > $1.range.location }) {
            block.removeAttribute(.attachment, range: replacement.range)
            block.replaceCharacters(in: replacement.range, with: replacement.text)
            if let rise = replacement.rise {
                raise(NSRange(location: replacement.range.location, length: (replacement.text as NSString).length), of: block, by: rise)
            }
        }
    }

    /// Makes `range` of `block` a footnote marker's text: `EditorMetrics.footnoteScale` of the font it was in, its baseline
    /// `rise` above the text's.
    private static func raise(_ range: NSRange, of block: NSMutableAttributedString, by rise: CGFloat) {
        guard range.length > 0, let font = block.attribute(.font, at: range.location, effectiveRange: nil) as? PlatformFont else {
            return
        }
        let smaller = PlatformFont.make(font.fontDescriptor, size: (font.pointSize * EditorMetrics.footnoteScale).rounded()) ?? font
        block.addAttributes([.font: smaller, .baselineOffset: rise], range: range)
    }

    /// The markers of the list items `leaf` opens, outermost first: those `previous` isn't in. A block can open more than
    /// one, as a note that starts with a list does. The copy's first block shows only the innermost: one that starts at
    /// a nested item is still inside the items around it, whose own text wasn't copied.
    private static func markers(of leaf: Leaf, after previous: Leaf?) -> [String] {
        var markers: [String] = []
        var depth = 0
        for case .listItem(let item) in leaf.containers.frames {
            if !(previous?.containers.frames.contains { $0.id == item.itemID } ?? false) {
                markers.append(BlockRenderer.marker(for: item, depth: depth))
            }
            depth += 1
        }
        return previous == nil ? markers.suffix(1) : markers
    }

    private static func indent(_ block: NSMutableAttributedString, by indent: CGFloat) {
        guard indent > 0, block.length > 0 else {
            return
        }
        block.enumerateAttribute(.paragraphStyle, in: NSRange(location: 0, length: block.length)) { value, range, _ in
            let style = ((value as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle) ?? NSMutableParagraphStyle()
            style.headIndent += indent
            style.firstLineHeadIndent += indent
            block.addAttribute(.paragraphStyle, value: style, range: range)
        }
    }

    /// Text to put in place of a character standing in for something: a footnote marker's with its `rise`.
    private struct Replacement {
        let range: NSRange
        let text: String
        var rise: CGFloat?
    }
}
