import CoreGraphics

/// Spacing and column measurements for the WYSIWYG editor. Gaps are in em, multiples of the body text size, so they
/// scale with the configured text size and line spacing. All of it is display-only and never written to the file.
public enum EditorMetrics {
    /// Between two paragraphs, and the default between any two blocks.
    public static let paragraphGap: CGFloat = 0.75
    /// Below a heading: tighter than `paragraphGap`, so a heading reads as part of the section it opens.
    public static let headingFollowingGap: CGFloat = 0.35
    /// Above a heading that follows other content: at least `paragraphGap`, so sections separate clearly.
    public static let headingPrecedingGap: CGFloat = 1.1
    /// Between items of the same list, which stay visually grouped.
    public static let listItemGap: CGFloat = 0.2
    /// The default maximum width of the readable column, in points.
    public static let readableColumnWidth: CGFloat = 720
    /// Source mode's margin around its text, in points: horizontal, then vertical.
    public static let sourceTextInset = CGSize(width: 24, height: 20)

    /// The gap, in em, above a block of kind `next` that follows a block of kind `previous`.
    public static func gap(after previous: BlockSpacingKind, before next: BlockSpacingKind) -> CGFloat {
        if previous == .heading {
            return headingFollowingGap
        }
        if next == .heading {
            return headingPrecedingGap
        }
        if previous == .listItem, next == .listItem {
            return listItemGap
        }
        return paragraphGap
    }
}

/// How a block participates in inter-block spacing.
public enum BlockSpacingKind: Sendable {
    case paragraph
    case heading
    case listItem
    /// Quotes, code blocks, tables, rules, and every other block, which take the paragraph gap.
    case other
}
