import Foundation
import MarkneatKit

/// Builds a document's height index from estimates: each leaf's kind, display length, and neighbors, never its laid-out
/// text, so a 100 MB document's index takes one pass over its leaves. Estimates only steer the scroller; blocks are
/// measured exactly before they're shown, and anchor correction absorbs the difference.
nonisolated package enum BlockEstimator {
    /// A document's index and the long blocks it splits into segments.
    package struct Built {
        package var index: BlockHeightIndex
        package var segmented: [BlockID: SegmentedText]
        /// Each segmented block's leaf index.
        package var segmentedLeaves: [BlockID: Int]
    }

    /// Body text's average character width and line height, in em, in the default theme (the system font and
    /// `EditorTheme.defaultLineSpacing`), which the index's `TextScales` take to the theme shown.
    package static let bodyCharacterWidth = 0.5
    package static let bodyLineHeight = 1.2 + Double(EditorTheme.defaultLineSpacing)
    /// Monospaced code text's line height, and how many characters an average line of a raw or HTML block holds before
    /// it wraps. Code doesn't wrap: it has a line per line break, however long.
    package static let codeLineHeight = Double(EditorMetrics.codeScale) * 1.2 + Double(EditorMetrics.codeLineSpacing)
    package static let codeCharactersPerLine = 40.0
    /// The width of a first line, in em, past which body text is taken to wrap.
    package static let firstLineWidth = 40.0

    package static func build(_ document: MarkdownDocument, pointsPerEm: Double, width: Double, scales: TextScales = .assumed) -> Built {
        var entries: [HeightEntry] = []
        entries.reserveCapacity(document.leaves.count)
        var segmented: [BlockID: SegmentedText] = [:]
        var segmentedLeaves: [BlockID: Int] = [:]
        var previous: Leaf?
        for (leafIndex, leaf) in document.leaves.enumerated() {
            if let text = appendItems(for: leaf, after: previous, in: document, to: &entries) {
                segmented[leaf.id] = text
                segmentedLeaves[leaf.id] = leafIndex
            }
            previous = leaf
        }
        let index = BlockHeightIndex(entries: PersistentBTree(entries), pointsPerEm: pointsPerEm, width: width, scales: scales)
        return Built(index: index, segmented: segmented, segmentedLeaves: segmentedLeaves)
    }

    /// Appends one leaf's estimated items, after `previous`, to `entries`: one, or one per segment of a long raw block,
    /// whose segmented text it returns. It appends rather than returning an array, which would allocate once per leaf
    /// across a whole document's build.
    package static func appendItems(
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
    package static func gapEm(after previous: Leaf, before next: Leaf) -> Double {
        if case .tableRow(let above) = previous.kind, case .tableRow(let below) = next.kind, above.table == below.table {
            return Double(EditorMetrics.tableRowGap)
        }
        // Two lists one after the other are apart like any two blocks, not like items of one list.
        if listsMeet(after: previous, before: next) {
            return Double(EditorMetrics.paragraphGap)
        }
        return Double(EditorMetrics.gap(after: spacingKind(of: previous), before: spacingKind(of: next)))
    }

    /// Whether `previous` ends one list and `next` starts another, both outermost.
    package static func listsMeet(after previous: Leaf, before next: Leaf) -> Bool {
        guard let above = previous.containers.frames.first, let below = next.containers.frames.first,
              case .listItem(let aboveItem) = above, case .listItem(let belowItem) = below else {
            return false
        }
        return aboveItem.listID != belowItem.listID
    }

    package static func spacingKind(of leaf: Leaf) -> BlockSpacingKind {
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

    package static func entry(for leaf: Leaf, gap: Double) -> HeightEntry {
        let characters = Double(leaf.summary.displayLength)
        switch leaf.kind {
        case .paragraph, .heading:
            var scale = 1.0
            if case .heading(let level, _) = leaf.kind {
                scale = Double(EditorMetrics.headingScales[min(max(level, 1), EditorMetrics.headingScales.count) - 1])
            }
            let lineHeight = bodyLineHeight * scale
            let textWidth = characters * bodyCharacterWidth * scale
            let area = max(textWidth - firstLineWidth, 0) * lineHeight
            return HeightEntry(gap: gap, fixed: lineHeight, area: area, role: leaf.kind == .paragraph ? .body : .heading, startsLeaf: true)
        case .code, .frontMatter:
            let lines = Double(leaf.summary.breaks + 1)
            return HeightEntry(gap: gap, fixed: lines * codeLineHeight + panelPadding, area: 0, role: .code, startsLeaf: true)
        case .raw(.footnoteDefinition):
            // Shown rendered, as it usually is, as body text: a line per line in its source, wrapping as a paragraph does,
            // and a paragraph's gap between lines, as between notes written one after another.
            let lines = Double(leaf.summary.breaks + 1)
            let area = max(characters * bodyCharacterWidth - lines * firstLineWidth, 0) * bodyLineHeight
            let fixed = lines * (bodyLineHeight + Double(EditorMetrics.paragraphGap)) - Double(EditorMetrics.paragraphGap)
            return HeightEntry(gap: gap, fixed: fixed, area: area, role: .body, startsLeaf: true)
        case .raw:
            // Wrapped: at least a line per line break.
            let lines = max(Double(leaf.summary.breaks + 1), (characters / codeCharactersPerLine).rounded(.up))
            return HeightEntry(gap: gap, fixed: lines * codeLineHeight, area: 0, role: .code, startsLeaf: true)
        case .htmlBlock:
            // Shown rendered, as it usually is, as body text, its source's lines say little about the text's.
            let lines = max((characters / codeCharactersPerLine).rounded(.up), 1)
            return HeightEntry(gap: gap, fixed: lines * codeLineHeight, area: 0, role: .body, startsLeaf: true)
        case .tableRow(let row):
            // A delimiter row shows nothing, with no line to scale; a row is a line of body text between its cells' padding.
            guard row.role != .delimiter else {
                return HeightEntry(gap: gap, fixed: 0, area: 0, role: .other, startsLeaf: true)
            }
            let height = bodyLineHeight + 2 * Double(EditorMetrics.tableCellVerticalPadding)
            return HeightEntry(gap: gap, fixed: height, area: 0, role: .body, startsLeaf: true, endsSpaced: true)
        case .empty:
            return HeightEntry(gap: gap, fixed: codeLineHeight, area: 0, role: .body, startsLeaf: true)
        case .thematicBreak:
            return HeightEntry(gap: gap, fixed: bodyLineHeight, area: 0, role: .other, startsLeaf: true)
        }
    }

    private static func segmentEntry(of leaf: Leaf, segment: Int, of segments: Int, gap: Double) -> HeightEntry {
        switch leaf.kind {
        case .paragraph, .heading:
            // A huge paragraph's segments are plain body text, about as long as each other.
            let area = Double(BlockRenderer.paragraphSegmentLength) * bodyCharacterWidth * bodyLineHeight
            return HeightEntry(gap: gap, fixed: bodyLineHeight, area: area, role: .body, startsLeaf: segment == 0, endsSpaced: segment < segments - 1)
        default:
            break
        }
        // Every segment but the last holds `segmentLines` lines (`SegmentedText`), and code's last what's left; a raw or
        // HTML block's lines wrap, which `segmentLines` stands in for.
        let lines = segment < segments - 1 || !isPanel(leaf.kind)
            ? Double(BlockRenderer.segmentLines)
            : Double(max(leaf.summary.breaks + 1 - (segments - 1) * BlockRenderer.segmentLines, 1))
        var fixed = lines * codeLineHeight
        if isPanel(leaf.kind) {
            fixed += (segment == 0 ? panelPadding / 2 : 0) + (segment == segments - 1 ? panelPadding / 2 : 0)
        }
        return HeightEntry(gap: gap, fixed: fixed, area: 0, role: .code, startsLeaf: segment == 0, endsSpaced: segment < segments - 1)
    }

    /// Segment `segment` of `text`, `leaf`'s, estimated from what it holds: an edit can leave a segment with more lines,
    /// or fewer, than one split afresh (`SegmentedText.following`).
    package static func segmentEntry(of leaf: Leaf, text: SegmentedText, segment: Int, gap: Double) -> HeightEntry {
        let segments = text.segmentCount
        switch leaf.kind {
        case .paragraph, .heading:
            let area = Double(text.shownUTF16Count(ofSegment: segment)) * bodyCharacterWidth * bodyLineHeight
            return HeightEntry(gap: gap, fixed: bodyLineHeight, area: area, role: .body, startsLeaf: segment == 0, endsSpaced: segment < segments - 1)
        default:
            break
        }
        let lines = text.segment(segment).utf8.reduce(1) { $1 == 10 ? $0 + 1 : $0 }
        var fixed = Double(lines) * codeLineHeight
        if isPanel(leaf.kind) {
            fixed += (segment == 0 ? panelPadding / 2 : 0) + (segment == segments - 1 ? panelPadding / 2 : 0)
        }
        return HeightEntry(gap: gap, fixed: fixed, area: 0, role: .code, startsLeaf: segment == 0, endsSpaced: segment < segments - 1)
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
