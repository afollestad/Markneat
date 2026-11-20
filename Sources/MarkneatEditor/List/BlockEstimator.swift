import Foundation
import MarkneatKit

/// Builds a document's height index from estimates: each leaf's kind, display length, and neighbors, never its laid-out
/// text, so a 100 MB document's index takes one pass over its leaves. Estimates only steer the scroller; blocks are
/// measured exactly before they're shown, and anchor correction absorbs the difference.
nonisolated enum BlockEstimator {
    /// A document's index and the long blocks it splits into segments.
    struct Built {
        var index: BlockHeightIndex
        var segmented: [BlockID: SegmentedText]
    }

    /// Body text's average character width and line height, in em, from the system font and `EditorTheme.defaultLineSpacing`.
    static let bodyCharacterWidth = 0.5
    static let bodyLineHeight = 1.2 + Double(EditorTheme.defaultLineSpacing)
    /// Monospaced code text's line height, and how many characters an average line of a raw or HTML block holds before
    /// it wraps. Code doesn't wrap: it has a line per line break, however long.
    static let codeLineHeight = Double(EditorTheme.codeScale) * 1.2 + 0.2
    static let codeCharactersPerLine = 40.0
    /// The width of a first line, in em, past which body text is taken to wrap.
    static let firstLineWidth = 40.0

    static func build(_ document: MarkdownDocument, pointsPerEm: Double, width: Double) -> Built {
        var entries: [HeightEntry] = []
        entries.reserveCapacity(document.leaves.count)
        var segmented: [BlockID: SegmentedText] = [:]
        var previous: Leaf?
        for leaf in document.leaves {
            if let text = appendItems(for: leaf, after: previous, in: document, to: &entries) {
                segmented[leaf.id] = text
            }
            previous = leaf
        }
        return Built(index: BlockHeightIndex(entries: PersistentBTree(entries), pointsPerEm: pointsPerEm, width: width), segmented: segmented)
    }

    /// Appends one leaf's estimated items, after `previous`, to `entries`: one, or one per segment of a long raw block,
    /// whose segmented text it returns. It appends rather than returning an array, which would allocate once per leaf
    /// across a whole document's build.
    static func appendItems(
        for leaf: Leaf,
        after previous: Leaf?,
        in document: MarkdownDocument,
        to entries: inout [HeightEntry]
    ) -> SegmentedText? {
        let gap = previous.map { gapEm(after: $0, before: leaf) } ?? 0
        guard let text = BlockRenderer.segmentedText(of: leaf, in: document) else {
            entries.append(entry(for: leaf, gap: gap))
            return nil
        }
        for segment in 0..<text.segmentCount {
            entries.append(segmentEntry(of: leaf, segment: segment, of: text.segmentCount, gap: segment == 0 ? gap : 0))
        }
        return text
    }

    /// The gap above `next`, in em, from `EditorMetrics`: none between rows of one table.
    static func gapEm(after previous: Leaf, before next: Leaf) -> Double {
        if case .tableRow(let above) = previous.kind, case .tableRow(let below) = next.kind, above.table == below.table {
            return Double(EditorMetrics.tableRowGap)
        }
        // Two lists one after the other are apart like any two blocks, not like items of one list.
        if let above = previous.containers.frames.first, let below = next.containers.frames.first,
           case .listItem(let aboveItem) = above, case .listItem(let belowItem) = below, aboveItem.listID != belowItem.listID {
            return Double(EditorMetrics.paragraphGap)
        }
        return Double(EditorMetrics.gap(after: spacingKind(of: previous), before: spacingKind(of: next)))
    }

    static func spacingKind(of leaf: Leaf) -> BlockSpacingKind {
        if case .heading = leaf.kind {
            return .heading
        }
        if leaf.containers.listItem != nil {
            return .listItem
        }
        if leaf.kind == .paragraph {
            return .paragraph
        }
        return .other
    }

    private static func entry(for leaf: Leaf, gap: Double) -> HeightEntry {
        let characters = Double(leaf.summary.displayLength)
        switch leaf.kind {
        case .paragraph, .heading:
            var scale = 1.0
            if case .heading(let level, _) = leaf.kind {
                scale = Double(EditorTheme.headingScales[min(max(level, 1), EditorTheme.headingScales.count) - 1])
            }
            let lineHeight = bodyLineHeight * scale
            let textWidth = characters * bodyCharacterWidth * scale
            let area = max(textWidth - firstLineWidth, 0) * lineHeight
            return HeightEntry(fixed: gap + lineHeight, area: area, gap: gap, isMeasured: false, startsLeaf: true)
        case .code, .frontMatter:
            let lines = Double(leaf.summary.breaks + 1)
            return HeightEntry(fixed: gap + lines * codeLineHeight + panelPadding, area: 0, gap: gap, isMeasured: false, startsLeaf: true)
        case .raw:
            // Wrapped: at least a line per line break.
            let lines = max(Double(leaf.summary.breaks + 1), (characters / codeCharactersPerLine).rounded(.up))
            return HeightEntry(fixed: gap + lines * codeLineHeight, area: 0, gap: gap, isMeasured: false, startsLeaf: true)
        case .htmlBlock:
            // Shown rendered, as it usually is, its source's lines say little about the text's.
            let lines = max((characters / codeCharactersPerLine).rounded(.up), 1)
            return HeightEntry(fixed: gap + lines * codeLineHeight, area: 0, gap: gap, isMeasured: false, startsLeaf: true)
        case .tableRow(let row):
            // A delimiter row shows nothing; a row is a line of body text between its cells' padding.
            let height = row.role == .delimiter ? 0 : bodyLineHeight + 2 * Double(EditorMetrics.tableCellVerticalPadding)
            return HeightEntry(fixed: gap + height, area: 0, gap: gap, isMeasured: false, startsLeaf: true)
        case .empty:
            return HeightEntry(fixed: gap + codeLineHeight, area: 0, gap: gap, isMeasured: false, startsLeaf: true)
        case .thematicBreak:
            return HeightEntry(fixed: gap + bodyLineHeight, area: 0, gap: gap, isMeasured: false, startsLeaf: true)
        }
    }

    private static func segmentEntry(of leaf: Leaf, segment: Int, of segments: Int, gap: Double) -> HeightEntry {
        switch leaf.kind {
        case .paragraph, .heading:
            // A huge paragraph's segments are plain body text, about as long as each other.
            let area = Double(BlockRenderer.paragraphSegmentLength) * bodyCharacterWidth * bodyLineHeight
            return HeightEntry(fixed: gap + bodyLineHeight, area: area, gap: gap, isMeasured: false, startsLeaf: segment == 0)
        default:
            break
        }
        // Every segment but the last holds `segmentLines` lines (`SegmentedText`), and code's last what's left; a raw or
        // HTML block's lines wrap, which `segmentLines` stands in for.
        let lines = segment < segments - 1 || !isPanel(leaf.kind)
            ? Double(BlockRenderer.segmentLines)
            : Double(max(leaf.summary.breaks + 1 - (segments - 1) * BlockRenderer.segmentLines, 1))
        var fixed = gap + lines * codeLineHeight
        if isPanel(leaf.kind) {
            fixed += (segment == 0 ? panelPadding / 2 : 0) + (segment == segments - 1 ? panelPadding / 2 : 0)
        }
        return HeightEntry(fixed: fixed, area: 0, gap: gap, isMeasured: false, startsLeaf: segment == 0)
    }

    private static func isPanel(_ kind: LeafKind) -> Bool {
        switch kind {
        case .code, .frontMatter:
            true
        default:
            false
        }
    }

    /// A panel's padding above and below its text together, in em (`BlockRenderer`).
    private static let panelPadding = 1.2
}
