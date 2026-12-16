import AppKit
import MarkneatEditorCore
import MarkneatKit

/// The lines VoiceOver reads by, as a text view's are: where a mounted block's text wraps, as it's laid out, and
/// elsewhere `DocumentText`'s, a whole paragraph each, since only mounted blocks are laid out. A wrapping block adds
/// lines to the numbers of every line after it, so those numbers change as the view scrolls; VoiceOver asks for a line's
/// number and then its range, keeping neither.
extension BlockListView {
    /// What VoiceOver has read of the text, which the list keeps until the text changes (`accessibilityValueDidChange()`):
    /// the links, images, footnote markers and notes' openings it asked about, which must outlive the text it fetched
    /// them with (`InlineAccessibilityElement`), and where mounted blocks' lines start, which each line query would
    /// otherwise find again from every line of every mounted block (a long paragraph has thousands).
    struct AccessibilityReads {
        var elements: [InlineAccessibilityElement.Key: InlineAccessibilityElement] = [:]
        var lineStarts: [LineStartsKey: KnownLineStarts] = [:]
    }

    /// A block's view: its segment's, in a block shown in segments.
    struct LineStartsKey: Hashable {
        let id: BlockID
        let segment: Int
    }

    /// A block's line starts as its view laid them out, which hold while that view shows the same text laid out the same
    /// way: not at another width, nor once an image in it has loaded (`TextBlockView.layoutVersion`).
    struct KnownLineStarts {
        weak var view: TextBlockView?
        let textVersion: Int
        let layoutVersion: Int
        let starts: [Int]
    }

    /// A mounted block whose text wraps onto more lines than its breaks make, and where each of its lines starts, in its
    /// leaf's offsets in `DocumentText`.
    struct WrappedLeaf {
        let leafIndex: Int
        let starts: [Int]
        /// How many more lines it has than its leaf has in `DocumentText`.
        let extra: Int
    }

    /// The line holding `offset` of the text (`DocumentText.line(containing:)`). A caret at a wrap shows at the end of the
    /// line before it when `upstream` (⌘→ put it there), and is on that line.
    func accessibilityLine(containing offset: Int, upstream: Bool = false) -> Int? {
        guard let text = accessibleText, let line = text.line(containing: offset) else {
            return nil
        }
        let wrapped = wrappedLeaves()
        guard !wrapped.isEmpty, let (leafIndex, start) = text.leaf(containing: min(offset, text.length - 1)) else {
            return line
        }
        var shift = 0
        for leaf in wrapped {
            if leaf.leafIndex == leafIndex {
                let local = min(offset, text.length - 1) - start
                var within = leaf.starts.lastIndex { $0 <= local } ?? 0
                // Only at a wrap, not where a break starts the line.
                if upstream, within > 0, leaf.starts[within] == local, text.line(containing: offset - 1) == line {
                    within -= 1
                }
                return text.firstLine(ofLeaf: leafIndex) + shift + within
            }
            if leaf.leafIndex > leafIndex {
                break
            }
            shift += leaf.extra
        }
        return line + shift
    }

    /// Line `line`'s range of the text, its ending break included (`DocumentText.range(ofLine:)`); a wrapped line ends
    /// where the next starts.
    func accessibilityRange(ofLine line: Int) -> Range<Int>? {
        guard let text = accessibleText else {
            return nil
        }
        var shift = 0
        for leaf in wrappedLeaves() {
            let first = text.firstLine(ofLeaf: leaf.leafIndex) + shift
            if line < first {
                break
            }
            if line < first + leaf.starts.count {
                let start = text.start(ofLeaf: leaf.leafIndex)
                let within = line - first
                let end = within + 1 < leaf.starts.count ? leaf.starts[within + 1] : engine.length(ofLeaf: leaf.leafIndex) + 1
                return (start + leaf.starts[within])..<(start + end)
            }
            shift += leaf.extra
        }
        return text.range(ofLine: line - shift)
    }

    /// The mounted blocks whose text wraps, in the document's order: blocks that hold a caret, not code (whose lines never
    /// wrap) nor a table's rows, whose lines run across cells.
    func wrappedLeaves() -> [WrappedLeaf] {
        guard let document = engine.document else {
            return []
        }
        var leaves: [WrappedLeaf] = []
        var segmentedLeaves = Set<Int>()
        for (item, block) in engine.mounted {
            let leafIndex = engine.index.leaf(ofItem: item)
            let view = block.view.textBlock
            guard leafIndex < document.leaves.count, engine.holdsCaret(leafIndex), view.tableLook == nil, view.rendered?.wraps == true else {
                continue
            }
            let segments = engine.segmented[document.leaves[leafIndex].id]
            guard segments == nil || segmentedLeaves.insert(leafIndex).inserted,
                  let starts = segments.map({ lineStarts(ofLeaf: leafIndex, in: $0) }) ?? lineStarts(of: view, leaf: leafIndex) else {
                continue
            }
            let extra = starts.count - document.leaves[leafIndex].summary.breaks - 1
            if extra > 0 {
                leaves.append(WrappedLeaf(leafIndex: leafIndex, starts: starts, extra: extra))
            }
        }
        return leaves.sorted { $0.leafIndex < $1.leafIndex }
    }

    /// Where the lines of leaf `leafIndex`, shown in `segments`, start: as its mounted segments lay them out, and in the
    /// rest, which aren't laid out, at each segment's start and after each break.
    private func lineStarts(ofLeaf leafIndex: Int, in segments: SegmentedText) -> [Int]? {
        guard let text = accessibleText else {
            return nil
        }
        let firstItem = engine.index.firstItem(ofLeaf: leafIndex)
        let leafStart = text.start(ofLeaf: leafIndex)
        let length = engine.length(ofLeaf: leafIndex)
        var starts: [Int] = []
        for segment in 0..<segments.segmentCount {
            var own: [Int] = []
            if let view = engine.mounted[firstItem + segment]?.view.textBlock, let laidOut = lineStarts(of: view, leaf: leafIndex) {
                own = laidOut
            } else {
                var start = min(segments.utf16Offset(ofSegment: segment), length)
                let end = segment + 1 < segments.segmentCount ? min(segments.utf16Offset(ofSegment: segment + 1), length) : length
                while start < end, let line = text.line(containing: leafStart + start), let range = text.range(ofLine: line) {
                    own.append(start)
                    start = range.upperBound - leafStart
                }
            }
            starts += own.filter { $0 > starts.last ?? -1 }
        }
        return starts.isEmpty ? nil : starts
    }

    /// Where each of the lines `view` lays its text out on starts, in leaf `leafIndex`'s offsets in `DocumentText`.
    private func lineStarts(of view: TextBlockView, leaf leafIndex: Int) -> [Int]? {
        guard let document = engine.document, let item = engine.item(of: view), let layoutManager = view.layoutManager,
              layoutManager.numberOfGlyphs > 0 else {
            return nil
        }
        let key = LineStartsKey(id: document.leaves[leafIndex].id, segment: item - engine.index.firstItem(ofLeaf: leafIndex))
        if let known = accessibilityReads.lineStarts[key], known.view === view, known.textVersion == view.textVersion,
           known.layoutVersion == view.layoutVersion {
            return known.starts
        }
        let length = engine.length(ofLeaf: leafIndex)
        var starts = [min(engine.modelPosition(ofShown: DocumentPosition(index: leafIndex, offset: engine.modelOffset(0, in: view))).offset, length)]
        layoutManager.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: layoutManager.numberOfGlyphs)) { _, _, _, glyphs, _ in
            let shown = self.engine.modelOffset(layoutManager.characterIndexForGlyph(at: glyphs.location), in: view)
            let start = min(self.engine.modelPosition(ofShown: DocumentPosition(index: leafIndex, offset: shown)).offset, length)
            if let last = starts.last, start > last {
                starts.append(start)
            }
        }
        // An empty last line (text ending in a break) is TextKit's extra line fragment, which enumerating lines leaves out.
        if layoutManager.extraLineFragmentTextContainer != nil, let storage = view.textStorage {
            let shown = engine.modelOffset(storage.length, in: view)
            let end = min(engine.modelPosition(ofShown: DocumentPosition(index: leafIndex, offset: shown)).offset, length)
            if let last = starts.last, end > last {
                starts.append(end)
            }
        }
        accessibilityReads.lineStarts[key] = KnownLineStarts(
            view: view, textVersion: view.textVersion, layoutVersion: view.layoutVersion, starts: starts
        )
        return starts
    }
}
