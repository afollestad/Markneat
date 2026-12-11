import MarkneatKit

/// A footnote shown in place, rendered: each note its leaf defines as its label's marker, what it says (`flattened`),
/// hanging past the marker as a list item's text does, then a link back (`↩︎`, carrying
/// `SemanticAttributes.footnoteBacklink`). Like rendered HTML, it takes no typing: editing shows the source
/// (`revealsSource`).
nonisolated extension BlockRenderer {
    /// The notes `leaf` shows rendered: none where it reads as anything besides notes (`MarkdownDocument.notes(in:)`), or
    /// one holds a block the editor shows only as written (a table, HTML, a divider, a raw block); exports render those.
    package static func shownNotes(of leaf: Leaf, in document: MarkdownDocument) -> [FootnoteNote]? {
        guard let notes = document.notes(in: leaf), notes.allSatisfy({ $0.blocks.leaves.allSatisfy { isFlattened($0.kind) } }) else {
            return nil
        }
        return notes
    }

    package static func noteText(_ notes: [FootnoteNote], theme: EditorTheme, images: ImageContext? = nil) -> NSAttributedString {
        let result = NSMutableAttributedString()
        // Wide enough for a three-digit label, so numbered notes' text lines up past note 99.
        let digits = FootnoteCell.attachment(label: "000", font: theme.bodyFont, within: [], color: theme.accent)
        let least = max((theme.pointsPerEm * EditorMetrics.listIndent).rounded(), hang(past: digits, theme: theme))
        for note in notes {
            let apart = result.length > 0
            let cell = FootnoteCell.attachment(label: note.label, font: theme.bodyFont, within: [], color: theme.accent)
            // A wider label hangs its note further, so its first line starts where the rest do.
            let indent = max(least, hang(past: cell, theme: theme))
            let text = flattened(note.blocks, theme: theme, images: images, indent: indent) { index, style in
                guard index == 0 else {
                    return
                }
                // The marker hangs at the margin; a list the note opens with steps on to its own stop.
                style.firstLineHeadIndent = 0
                style.tabStops = [NSTextTab(textAlignment: .natural, location: indent)] + style.tabStops.filter { $0.location > indent }
                style.paragraphSpacingBefore = apart ? (theme.pointsPerEm * EditorMetrics.paragraphGap).rounded() : 0
            }
            let style = text.length > 0 ? text.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle : nil
            let attributes: [NSAttributedString.Key: Any] = [
                .font: theme.bodyFont,
                .foregroundColor: theme.accent,
                .paragraphStyle: style ?? hanging(indent, apart: apart, theme: theme)
            ]
            let marker = NSMutableAttributedString(string: "\u{FFFC}\t", attributes: attributes)
            marker.addAttribute(.attachment, value: cell, range: NSRange(location: 0, length: 1))
            text.insert(marker, at: 0)
            var back = attributes
            back[.paragraphStyle] = text.attribute(.paragraphStyle, at: text.length - 1, effectiveRange: nil)
            text.append(NSAttributedString(string: " ", attributes: back))
            back[SemanticAttributes.footnoteBacklink] = note.label
            text.append(NSAttributedString(string: "\u{21A9}\u{FE0E}", attributes: back))
            if apart {
                // The line break ends the note before: its paragraph's.
                var end = result.attributes(at: result.length - 1, effectiveRange: nil)
                end[SemanticAttributes.footnoteBacklink] = nil
                result.append(NSAttributedString(string: "\n", attributes: end))
            }
            result.append(text)
        }
        return NSAttributedString(attributedString: result)
    }

    /// How far a note's text hangs past `marker`, in points.
    private static func hang(past marker: NSTextAttachment, theme: EditorTheme) -> CGFloat {
        let width = AttachmentCell.of(marker)?.cellSize().width ?? 0
        return (width + theme.pointsPerEm * EditorMetrics.footnoteMarkerGap).rounded(.up)
    }

    /// Whether the flattened text shows a block of `kind` as its kind shows elsewhere.
    private static func isFlattened(_ kind: LeafKind) -> Bool {
        switch kind {
        case .paragraph, .heading, .code, .empty:
            true
        case .htmlBlock, .thematicBreak, .raw, .tableRow, .frontMatter:
            false
        }
    }

    /// The paragraph style of a note saying nothing: its marker at the margin, before its text's stop.
    private static func hanging(_ indent: CGFloat, apart: Bool, theme: EditorTheme) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = (theme.pointsPerEm * theme.lineSpacing).rounded()
        style.headIndent = indent
        style.tabStops = [NSTextTab(textAlignment: .natural, location: indent)]
        style.paragraphSpacingBefore = apart ? (theme.pointsPerEm * EditorMetrics.paragraphGap).rounded() : 0
        return style
    }
}
