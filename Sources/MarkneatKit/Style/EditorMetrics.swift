import CoreGraphics

/// Spacing, column, and text-scale measurements for the WYSIWYG editor, which exports' style sheet (`ExportStyle`) reads
/// too, so a page is spaced as the document is here. Gaps and indents are in em, multiples of the body text size, so
/// they scale with the configured text size and line spacing. All of it is display-only and never written to the file.
public enum EditorMetrics {
    /// Between two paragraphs, and the default between any two blocks.
    public static let paragraphGap: CGFloat = 0.75
    /// Below a heading: tighter than `paragraphGap`, so a heading reads as part of the section it opens.
    public static let headingFollowingGap: CGFloat = 0.35
    /// Above a heading that follows other content: at least `paragraphGap`, so sections separate clearly.
    public static let headingPrecedingGap: CGFloat = 1.1
    /// Between items of the same list, which stay visually grouped.
    public static let listItemGap: CGFloat = 0.2
    /// Between rows of one table, which read as one grid.
    public static let tableRowGap: CGFloat = 0
    /// Space inside a table cell beside its text, on each side, and above and below it, in em.
    public static let tableCellSidePadding: CGFloat = 0.6
    public static let tableCellVerticalPadding: CGFloat = 0.35
    /// The least width a table column's text takes, in em, however little it holds: room to click into an empty cell.
    public static let tableNarrowestColumn: CGFloat = 3
    /// How far, in em, a wider column narrows to fit the table in its block, its text wrapping, before the table
    /// scrolls sideways instead.
    public static let tableShrunkColumn: CGFloat = 5
    /// How far each quote a block sits in indents it, in em; its bar sits in that space.
    public static let quoteIndent: CGFloat = 1.1
    /// A quote bar's width and its distance from the indent's leading edge, in em.
    public static let quoteBarWidth: CGFloat = 0.2
    public static let quoteBarInset: CGFloat = 0.2
    /// How far each list item a block sits in indents it, in em; the item's marker sits in that space.
    public static let listIndent: CGFloat = 1.6
    /// The space between a list marker and its item's text, in em.
    public static let markerGap: CGFloat = 0.45
    /// A task item's box, in em on a side.
    public static let checkboxSize: CGFloat = 0.95
    /// A block's drag handle's width, and the space between it and the block's edge (a list item's marker), in em.
    public static let handleWidth: CGFloat = 0.75
    public static let handleGap: CGFloat = 0.3
    /// The least space beside the column, in points, when the window is narrower than the readable width.
    public static let columnMargin: CGFloat = 32
    /// Space above the first block and below the last, in em.
    public static let documentTopPadding: CGFloat = 1.6
    public static let documentBottomPadding: CGFloat = 4
    /// Space between the lines of a heading, and of code and raw text, in em of body text, whatever the theme's line
    /// spacing (which body text takes); export's line heights read them too (`ExportStyle`).
    public static let headingLineSpacing: CGFloat = 0.15
    public static let codeLineSpacing: CGFloat = 0.2
    /// The default maximum width of the readable column, in points.
    public static let readableColumnWidth: CGFloat = 720
    /// Source mode's margin around its text, in points: horizontal, then vertical.
    public static let sourceTextInset = CGSize(width: 24, height: 20)
    /// Heading sizes, in em, for levels 1 through 6.
    public static let headingScales: [CGFloat] = [1.9, 1.5, 1.25, 1.1, 1.0, 0.9]
    /// Code and raw blocks' text size, in em.
    public static let codeScale: CGFloat = 0.88
    /// A footnote marker's label size, in em of the text around it.
    public static let footnoteScale: CGFloat = 0.7
    /// How far a footnote marker's baseline sits above its text's, in em of that text, at most: it rises only as far as
    /// the faces the text beside it may be in leave room (`FootnoteCell`).
    public static let footnoteRise: CGFloat = 0.33
    /// The least space between a footnote's marker and its text where the note shows in place, in em.
    public static let footnoteMarkerGap: CGFloat = 0.5
    /// The front matter header's gaps, in em: between tag pills (across and down), below the tags, between rows, above
    /// its buttons, between a row's name and value, and above its divider.
    public static let frontMatterTagGap: CGFloat = 0.35
    public static let frontMatterGapBelowTags: CGFloat = 0.7
    public static let frontMatterRowGap: CGFloat = 0.45
    public static let frontMatterGapAboveButtons: CGFloat = 0.7
    public static let frontMatterColumnGap: CGFloat = 1.2
    public static let frontMatterDividerGap: CGFloat = 0.6
    /// The text size of the header's buttons, then of its tag pills, in em.
    public static let frontMatterDetailScale: CGFloat = 0.88
    public static let frontMatterTagScale: CGFloat = 0.82
    /// A tag pill's height, the space inside it beside its text, and between its text and its ✕, in em.
    public static let frontMatterTagHeight: CGFloat = 1.5
    public static let frontMatterTagInset: CGFloat = 0.6
    public static let frontMatterTagSpacing: CGFloat = 0.25
    /// A tag pill's text size and height, in em, for a finger rather than a pointer.
    public static let frontMatterTouchTagScale: CGFloat = 0.94
    public static let frontMatterTouchTagHeight: CGFloat = 1.9
    /// The width of the input a new field is named in, and the least of the names' column, in em.
    public static let frontMatterNewFieldWidth: CGFloat = 5
    /// How far an input's box reaches past its field on each side, and its corners' radius, in em: beside it within the
    /// column, so the box's edge lines up with the pills', and above and below it outside its frame, so the rows stay put
    /// as the box comes and goes.
    public static let frontMatterInputOutset = CGSize(width: 0.3, height: 0.12)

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
