import MarkneatKit

/// Measures blocks off the main actor, each on a TextKit 1 stack of its own, for the items just past what's mounted in
/// the direction of scrolling: their exact heights reach the index before they appear, so the scroller and anchor
/// correction have less to make up. On-screen views measure with the same calculation (`height(of:in:block:)`),
/// so the two always agree.
nonisolated package enum BlockMeasurer {
    /// One item to measure: its rendered text, and the width its view would have.
    package struct Request: Sendable {
        package let item: Int
        package let block: RenderedBlock
        package let width: CGFloat

        package init(item: Int, block: RenderedBlock, width: CGFloat) {
            self.item = item
            self.block = block
            self.width = width
        }
    }

    package struct Result: Sendable {
        package let item: Int
        package let height: CGFloat
        package let firstLine: CGFloat

        package init(item: Int, height: CGFloat, firstLine: CGFloat) {
            self.item = item
            self.height = height
            self.firstLine = firstLine
        }
    }

    /// Stops early once its task is cancelled, as when the document or theme changed: the rest would be stale.
    @concurrent
    package static func measure(_ requests: [Request]) async -> [Result] {
        var results: [Result] = []
        for request in requests where !Task.isCancelled {
            let measured = measure(request.block, width: request.width)
            results.append(Result(item: request.item, height: measured.height, firstLine: measured.firstLine))
        }
        return results
    }

    /// How far the widest laid-out line reaches, by each line's own used rect: after an edit, `usedRect(for:)` reports
    /// the whole container's width, 10,000,000 points for code (`BlockMeasurer.unwrappedWidth`), so the block would
    /// scroll sideways into blank panel until shown again.
    package static func widestLine(in layoutManager: NSLayoutManager) -> CGFloat {
        var widest: CGFloat = 0
        layoutManager.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: layoutManager.numberOfGlyphs)) { _, used, _, _, _ in
            widest = max(widest, used.maxX)
        }
        return ceil(widest)
    }

    /// A mounted block laid out: its height and its first line's, and how wide its text runs, padding included: the
    /// block's width, or for code, which doesn't wrap, its longest line's, which its host scrolls across.
    package struct Layout {
        package let height: CGFloat
        package let firstLine: CGFloat
        package let contentWidth: CGFloat
    }

    /// Lays `block` out `width` points wide in a mounted view's `layoutManager` and `container`, the same calculation
    /// `measure` makes off the main actor; a table row with its columns as its view has them now. A front matter header
    /// stands `headerHeight` tall.
    package static func layOut(
        _ block: RenderedBlock,
        in layoutManager: BlockTextLayoutManager,
        container: NSTextContainer,
        width: CGFloat,
        headerHeight: CGFloat
    ) -> Layout {
        guard block.appearance != .tableDelimiter, block.appearance != .frontMatterHeader else {
            return Layout(height: headerHeight, firstLine: headerHeight, contentWidth: width)
        }
        let textWidth = textWidth(of: block, in: width)
        if container.size.width != textWidth {
            container.size = CGSize(width: textWidth, height: CGFloat.greatestFiniteMagnitude)
        }
        let delegate = delegate(for: block)
        let lineBreaks = lineBreaks(of: block, in: layoutManager, width: textWidth)
        if layoutManager.delegate !== delegate || layoutManager.lineBreaks != lineBreaks {
            // Lines already laid out keep the breaks and spacing they were given.
            layoutManager.delegate = delegate
            layoutManager.lineBreaks = lineBreaks
            let all = NSRange(location: 0, length: layoutManager.textStorage?.length ?? 0)
            layoutManager.invalidateLayout(forCharacterRange: all, actualCharacterRange: nil)
        }
        layoutManager.plannedWidth = block.balancesLines ? textWidth : nil
        layoutManager.ensureLayout(for: container)
        let contentWidth = block.table?.layout.width ?? (block.wraps ? width : widestLine(in: layoutManager) + 2 * block.sidePadding)
        let laid = height(of: layoutManager, in: container, block: block)
        return Layout(height: laid.height, firstLine: laid.firstLine, contentWidth: contentWidth)
    }

    /// The delegate laying out `block` takes: every one breaks lines only where `BlockLineBreaks` allows.
    package static func delegate(for block: RenderedBlock) -> any NSLayoutManagerDelegate {
        block.spacesLastLine ? SpacedLastLine.shared : BlockLineBreaks.shared
    }

    /// Where `block`'s lines may break laid out `width` points wide in `layoutManager`: as they've been planned since it
    /// was shown, edits and all, at that width.
    private static func lineBreaks(of block: RenderedBlock, in layoutManager: BlockTextLayoutManager, width: CGFloat) -> LineBreakPlan? {
        guard block.balancesLines, let storage = layoutManager.textStorage else {
            return nil
        }
        if layoutManager.plannedWidth == width {
            return layoutManager.lineBreaks
        }
        return LineBreakPlanner.plan(for: storage, width: width)
    }

    /// The width code, whose lines don't wrap (`RenderedBlock.wraps`), is laid out at: wider than any line.
    package static let unwrappedWidth: CGFloat = 10_000_000

    package static func measure(_ block: RenderedBlock, width: CGFloat) -> (height: CGFloat, firstLine: CGFloat) {
        if block.appearance == .tableDelimiter {
            return (0, 0)
        }
        let stack = Stack(block, width: width)
        return withExtendedLifetime(stack.storage) {
            height(of: stack.layoutManager, in: stack.container, block: block)
        }
    }

    /// Where each of `block`'s lines ends, down from the block's top (its top padding included), laid out as `measure`
    /// lays it out: the places a page may cut a block (`PrintPagination.breaksBetweenLines`). A table row's cells'
    /// lines sit side by side and needn't line up, so only where a line ends inside no other cell's line.
    package static func lineBottoms(of block: RenderedBlock, width: CGFloat) -> [CGFloat] {
        guard block.appearance != .tableDelimiter else {
            return []
        }
        let stack = Stack(block, width: width)
        var lines: [CGRect] = []
        withExtendedLifetime(stack.storage) {
            let layoutManager = stack.layoutManager
            layoutManager.ensureLayout(for: stack.container)
            layoutManager.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: layoutManager.numberOfGlyphs)) { rect, _, _, _, _ in
                lines.append(rect)
            }
        }
        guard block.table != nil else {
            return lines.map { block.topPadding + $0.maxY }
        }
        // The ends of the stretches lines cover, overlapping ones joined: a cut there goes through no line.
        var bottoms: [CGFloat] = []
        for line in lines.sorted(by: { $0.minY < $1.minY }) {
            if let last = bottoms.last, line.minY < last {
                bottoms[bottoms.count - 1] = max(last, line.maxY)
            } else {
                bottoms.append(line.maxY)
            }
        }
        return bottoms.map { block.topPadding + $0 }
    }

    /// How wide `block`'s text is laid out in a block `width` points wide: inside its padding; wider than any line, for
    /// code, which doesn't wrap; as wide as its columns, for a table row.
    package static func textWidth(of block: RenderedBlock, in width: CGFloat) -> CGFloat {
        if let table = block.table {
            return table.layout.width
        }
        return block.wraps ? max(width - 2 * block.sidePadding, 1) : unwrappedWidth
    }

    /// A laid-out block's height and its first line's, padding included. A table row's ends with its cells: the line
    /// after its last cell's break is no line of the row's. Lines that don't wrap (`wraps` false: code, front matter)
    /// all count as first lines: the index rescales the rest with the column's width (`BlockHeightIndex.setMeasured`),
    /// which would take a code block's lines for text wrapping across it, tall at a narrower window, short at a wider.
    package static func height(
        of layoutManager: NSLayoutManager,
        in container: NSTextContainer,
        block: RenderedBlock
    ) -> (height: CGFloat, firstLine: CGFloat) {
        layoutManager.ensureLayout(for: container)
        if block.table != nil {
            let extra = layoutManager.extraLineFragmentRect
            let bottom = ceil(extra.isEmpty ? layoutManager.usedRect(for: container).maxY : extra.minY)
            return (bottom, bottom)
        }
        let used = layoutManager.usedRect(for: container).height
        let extra = layoutManager.extraLineFragmentRect
        // The blank line after a closing line break is the extra line fragment, which no delegate is asked to space; a
        // click below it lands at the text's end, which is that line.
        let spacing = block.spacesLastLine && !extra.isEmpty ? SpacedLastLine.lineSpacing(in: layoutManager, at: Int.max) : 0
        let text = ceil(max(used, extra.height) + spacing)
        let padding = block.topPadding + block.bottomPadding
        guard block.wraps else {
            return (text + padding, text + padding)
        }
        let firstLine = layoutManager.numberOfGlyphs > 0 ? ceil(layoutManager.lineFragmentRect(forGlyphAt: 0, effectiveRange: nil).height) : text
        return (text + padding, min(text, firstLine) + padding)
    }
}

/// A TextKit 1 stack laying a block out as its view would. Keep `storage` alive while reading the layout: a layout
/// manager doesn't retain its storage.
nonisolated private struct Stack {
    let storage: NSTextStorage
    let layoutManager = BlockTextLayoutManager()
    let container: NSTextContainer

    init(_ block: RenderedBlock, width: CGFloat) {
        storage = NSTextStorage(attributedString: block.text)
        layoutManager.delegate = BlockMeasurer.delegate(for: block)
        let textWidth = BlockMeasurer.textWidth(of: block, in: width)
        container = NSTextContainer(size: CGSize(width: textWidth, height: CGFloat.greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        layoutManager.addTextContainer(container)
        storage.addLayoutManager(layoutManager)
        // From the storage, as the view plans: copying it fixes fonts the text lacks (emoji), which the plan is kept by.
        layoutManager.lineBreaks = block.balancesLines ? LineBreakPlanner.plan(for: storage, width: textWidth) : nil
    }
}
