import AppKit
import MarkneatKit

/// A copy as rich text, for apps that paste it (TextEdit, Mail, Pages): each block as the view renders it
/// (`BlockRenderer`), indented as deep as its containers, with list markers before items, links as links, images as
/// their alternative text, and footnote markers as their source.
///
/// Colors are left out: the view's are system colors that resolve to the appearance at hand, so dark mode's would paste
/// as white text.
nonisolated enum RichTextRenderer {
    static func rtf(of document: MarkdownDocument, theme: EditorTheme) -> Data? {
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
            default:
                break
            }
            // A note copies as its source, which a rendered one's text leaves out (its label, as a marker's cell).
            let rendered = BlockRenderer.render(
                leaf, segment: 0, segments: 1, in: document, theme: theme, revealsSource: leaf.kind == .raw(.footnoteDefinition)
            )
            let block = NSMutableAttributedString(attributedString: rendered.text)
            plain(block)
            if let marker = marker(of: leaf, after: previous) {
                let attributes = block.length > 0 ? block.attributes(at: 0, effectiveRange: nil) : [:]
                block.insert(NSAttributedString(string: marker + " ", attributes: attributes), at: 0)
            }
            indent(block, by: CGFloat(leaf.containers.depth) * theme.pointsPerEm * 1.5)
            if text.length > 0 {
                text.append(NSAttributedString(string: "\n"))
            }
            text.append(block)
        }
        return text.rtf(from: NSRange(location: 0, length: text.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
    }

    /// `block` without colors, the empty block's placeholder, image characters (their alternative text instead), or
    /// footnote markers' (their source), and with each link span a link.
    private static func plain(_ block: NSMutableAttributedString) {
        let whole = NSRange(location: 0, length: block.length)
        block.removeAttribute(.foregroundColor, range: whole)
        block.removeAttribute(.backgroundColor, range: whole)
        var replacements: [(NSRange, String)] = []
        block.enumerateAttributes(in: whole, options: .reverse) { attributes, range, _ in
            if attributes[SemanticAttributes.placeholder] != nil {
                replacements.append((range, ""))
                return
            }
            for (key, value) in attributes where SemanticAttributes.isSpanKey(key) {
                guard let token = value as? SpanToken else {
                    continue
                }
                if case .link(let link) = token.style, let url = URL(string: link.destination) {
                    block.addAttribute(.link, value: url, range: range)
                } else if case .image(let image) = token.style {
                    replacements.append((range, image.alt))
                } else if case .footnoteReference = token.style, let source = MarkdownSerializer.markdown(ofStandIn: token.style) {
                    replacements.append((range, source))
                }
            }
        }
        for (range, replacement) in replacements.sorted(by: { $0.0.location > $1.0.location }) {
            block.removeAttribute(.attachment, range: range)
            block.replaceCharacters(in: range, with: replacement)
        }
    }

    /// The marker of the list item `leaf` opens: one `previous` isn't in.
    private static func marker(of leaf: Leaf, after previous: Leaf?) -> String? {
        guard case .listItem(let item) = leaf.containers.frames.last,
              !(previous?.containers.frames.contains { $0.id == item.itemID } ?? false) else {
            return nil
        }
        let depth = leaf.containers.frames.filter { if case .listItem = $0 { true } else { false } }.count - 1
        return BlockListView.marker(for: item, depth: depth)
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
}
