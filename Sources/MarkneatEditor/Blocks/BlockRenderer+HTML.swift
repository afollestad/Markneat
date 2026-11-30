import AppKit
import MarkneatKit

/// An HTML block rendered: the blocks its elements stand for (`HTMLDisplay`), one paragraph each in the block's text,
/// styled as those kinds of block are elsewhere, aligned and running the way the HTML says, list items with their
/// markers, and lists and quotes indented. The view doesn't take typing while it shows this: editing shows the source (`revealsSource`).
nonisolated extension BlockRenderer {
    static func htmlText(_ display: HTMLDisplay, theme: EditorTheme, images: ImageContext? = nil) -> NSAttributedString {
        let document = display.document
        let result = NSMutableAttributedString()
        // The number each ordered list's next item shows.
        var numbers: [UInt64: Int] = [:]
        var previous: Leaf?
        for (index, leaf) in document.leaves.enumerated() {
            let shown = htmlPiece(document.content(at: index), kind: leaf.kind, theme: theme, images: images)
            let piece = NSMutableAttributedString(attributedString: shown)
            let indent = indent(of: leaf.containers, theme: theme)
            let opened = innermostItem(openedBy: leaf, after: previous)
            if let item = opened {
                let number = numbers[item.listID] ?? item.marker.start ?? 1
                if item.marker.isOrdered {
                    numbers[item.listID] = number + 1
                }
                let depth = leaf.containers.frames.count(where: { $0.listItem != nil }) - 1
                let marker = BlockListView.marker(for: item, depth: depth, number: number)
                var attributes = piece.attributes(at: 0, effectiveRange: nil)
                attributes[.font] = theme.bodyFont
                attributes[.foregroundColor] = NSColor.secondaryLabelColor
                piece.insert(NSAttributedString(string: marker + "\t", attributes: attributes), at: 0)
            }
            let style = NSMutableParagraphStyle()
            if let existing = piece.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle {
                style.setParagraphStyle(existing)
            }
            style.alignment = textAlignment(display.alignments[index])
            style.baseWritingDirection = writingDirection(display.directions[index])
            style.headIndent = indent
            style.firstLineHeadIndent = opened == nil ? indent : max(indent - (theme.pointsPerEm * EditorMetrics.listIndent).rounded(), 0)
            // Natural: a left-aligned stop takes no width in a right-to-left paragraph, leaving the marker against its text.
            style.tabStops = [NSTextTab(textAlignment: .natural, location: indent)]
            style.defaultTabInterval = indent > 0 ? indent : style.defaultTabInterval
            if let previous {
                let gap = BlockEstimator.gapEm(after: previous, before: leaf)
                style.paragraphSpacingBefore = (theme.pointsPerEm * CGFloat(gap)).rounded()
            }
            piece.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: piece.length))
            if previous != nil {
                result.append(NSAttributedString(string: "\n", attributes: piece.attributes(at: 0, effectiveRange: nil)))
            }
            result.append(piece)
            previous = leaf
        }
        return NSAttributedString(attributedString: result)
    }

    /// One block of the HTML's text, styled as its kind: inline text, code, or an empty item's line.
    private static func htmlPiece(_ content: LeafContent, kind: LeafKind, theme: EditorTheme, images: ImageContext?) -> NSAttributedString {
        switch content {
        case .inline(let inline):
            return inlineText(inline, kind: kind, theme: theme, images: images)
        case .text(let text):
            let attributes: [NSAttributedString.Key: Any] = [.font: theme.codeFont, .foregroundColor: NSColor.labelColor]
            return NSAttributedString(string: text.isEmpty ? emptyLine : text, attributes: attributes)
        case .cells, .none:
            return NSAttributedString(string: emptyLine, attributes: [.font: theme.bodyFont])
        }
    }

    /// The list item whose marker goes beside `leaf`: the innermost one it opens (the leaf before isn't in it).
    private static func innermostItem(openedBy leaf: Leaf, after previous: Leaf?) -> ListItemFrame? {
        guard case .listItem(let item) = leaf.containers.frames.last else {
            return nil
        }
        let shared = previous?.containers.frames.contains { $0.id == leaf.containers.frames.last?.id } ?? false
        return shared ? nil : item
    }

    /// How far a leaf's quotes and list items indent its text, in points, as they would a block of the document.
    private static func indent(of containers: ContainerPath, theme: EditorTheme) -> CGFloat {
        containers.frames.reduce(0) { total, frame in
            let ems = frame.listItem == nil ? EditorMetrics.quoteIndent : EditorMetrics.listIndent
            return total + (theme.pointsPerEm * ems).rounded()
        }
    }

    private static func writingDirection(_ direction: HTMLDisplay.Direction) -> NSWritingDirection {
        switch direction {
        case .natural:
            .natural
        case .leftToRight:
            .leftToRight
        case .rightToLeft:
            .rightToLeft
        }
    }

    private static func textAlignment(_ alignment: HTMLDisplay.Alignment) -> NSTextAlignment {
        switch alignment {
        case .natural:
            .natural
        case .left:
            .left
        case .center:
            .center
        case .right:
            .right
        }
    }
}
