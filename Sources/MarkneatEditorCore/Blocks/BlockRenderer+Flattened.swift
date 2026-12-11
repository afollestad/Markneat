import MarkneatKit

/// Blocks shown as one block's text, which takes no typing while it shows them: an HTML block's elements (`htmlText`) or
/// a footnote's blocks (`noteText`), one paragraph each, styled as those kinds of block are elsewhere, list items with
/// their markers, and lists and quotes indented.
nonisolated extension BlockRenderer {
    /// `document`'s leaves, one paragraph each, indented `indent` points past their own containers; `style` adjusts leaf
    /// `index`'s paragraph style.
    package static func flattened(
        _ document: MarkdownDocument,
        theme: EditorTheme,
        images: ImageContext?,
        indent extra: CGFloat = 0,
        style adjust: (Int, NSMutableParagraphStyle) -> Void = { _, _ in }
    ) -> NSMutableAttributedString {
        let result = NSMutableAttributedString()
        // The number each ordered list's next item shows.
        var numbers: [UInt64: Int] = [:]
        var previous: Leaf?
        for (index, leaf) in document.leaves.enumerated() {
            let shown = piece(document.content(at: index), kind: leaf.kind, theme: theme, images: images)
            let piece = NSMutableAttributedString(attributedString: shown)
            let indent = extra + indent(of: leaf.containers, theme: theme)
            let opened = innermostItem(openedBy: leaf, after: previous)
            if let item = opened {
                let number = numbers[item.listID] ?? item.marker.start ?? 1
                if item.marker.isOrdered {
                    numbers[item.listID] = number + 1
                }
                let depth = leaf.containers.frames.count(where: { $0.listItem != nil }) - 1
                let marker = Self.marker(for: item, depth: depth, number: number)
                var attributes = piece.attributes(at: 0, effectiveRange: nil)
                attributes[.font] = theme.bodyFont
                attributes[.foregroundColor] = PlatformColor.secondaryLabelColor
                piece.insert(NSAttributedString(string: marker + "\t", attributes: attributes), at: 0)
            }
            let style = NSMutableParagraphStyle()
            if let existing = piece.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle {
                style.setParagraphStyle(existing)
            }
            style.headIndent = indent
            style.firstLineHeadIndent = opened == nil ? indent : max(indent - (theme.pointsPerEm * EditorMetrics.listIndent).rounded(), 0)
            // Natural: a left-aligned stop takes no width in a right-to-left paragraph, leaving the marker against its text.
            style.tabStops = [NSTextTab(textAlignment: .natural, location: indent)]
            style.defaultTabInterval = indent > 0 ? indent : style.defaultTabInterval
            if let previous {
                let gap = BlockEstimator.gapEm(after: previous, before: leaf)
                style.paragraphSpacingBefore = (theme.pointsPerEm * CGFloat(gap)).rounded()
            }
            adjust(index, style)
            piece.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: piece.length))
            if previous != nil {
                result.append(NSAttributedString(string: "\n", attributes: piece.attributes(at: 0, effectiveRange: nil)))
            }
            result.append(piece)
            previous = leaf
        }
        return result
    }

    /// One block, styled as its kind: inline text, code, or an empty item's line.
    private static func piece(_ content: LeafContent, kind: LeafKind, theme: EditorTheme, images: ImageContext?) -> NSAttributedString {
        switch content {
        case .inline(let inline):
            return inlineText(inline, kind: kind, theme: theme, images: images)
        case .text(let text):
            let attributes: [NSAttributedString.Key: Any] = [.font: theme.codeFont, .foregroundColor: PlatformColor.labelColor]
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

    /// The marker an item shows: a bullet by depth, a task box's glyph, or an ordered item's `number` (what it shows,
    /// `displayNumber`), or the number written when that's unknown.
    package static func marker(for item: ListItemFrame, depth: Int, number: Int? = nil) -> String {
        if let task = item.task {
            return task ? "☑" : "☐"
        }
        switch item.marker {
        case .bullet:
            return ["•", "◦", "▪"][depth % 3]
        case let .ordered(_, written, delimiter):
            return "\(number ?? written)\(UnicodeScalar(delimiter))"
        }
    }
}
