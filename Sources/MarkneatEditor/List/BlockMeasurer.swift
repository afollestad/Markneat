import AppKit
import MarkneatKit

/// Measures blocks off the main actor, each on a TextKit 1 stack of its own, for the items just past what's mounted in
/// the direction of scrolling: their exact heights reach the index before they appear, so the scroller and anchor
/// correction have less to make up. On-screen views measure with the same calculation (`height(of:in:padding:)`), so
/// the two always agree.
nonisolated enum BlockMeasurer {
    /// One item to measure: its rendered text, and the width its view would have.
    struct Request: Sendable {
        let item: Int
        let block: RenderedBlock
        let width: CGFloat
    }

    struct Result: Sendable {
        let item: Int
        let height: CGFloat
        let firstLine: CGFloat
    }

    /// Stops early once its task is cancelled, as when the document or theme changed: the rest would be stale.
    @concurrent
    static func measure(_ requests: [Request]) async -> [Result] {
        var results: [Result] = []
        for request in requests where !Task.isCancelled {
            let measured = measure(request.block, width: request.width)
            results.append(Result(item: request.item, height: measured.height, firstLine: measured.firstLine))
        }
        return results
    }

    /// The width code, whose lines don't wrap (`RenderedBlock.wraps`), is laid out at: wider than any line.
    static let unwrappedWidth: CGFloat = 10_000_000

    static func measure(_ block: RenderedBlock, width: CGFloat) -> (height: CGFloat, firstLine: CGFloat) {
        let storage = NSTextStorage(attributedString: block.text)
        let layoutManager = NSLayoutManager()
        let textWidth = block.wraps ? max(width - 2 * block.sidePadding, 1) : unwrappedWidth
        let container = NSTextContainer(size: NSSize(width: textWidth, height: CGFloat.greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        layoutManager.addTextContainer(container)
        storage.addLayoutManager(layoutManager)
        return height(of: layoutManager, in: container, padding: block.topPadding + block.bottomPadding)
    }

    /// A laid-out block's height and its first line's, padding included.
    static func height(of layoutManager: NSLayoutManager, in container: NSTextContainer, padding: CGFloat) -> (height: CGFloat, firstLine: CGFloat) {
        layoutManager.ensureLayout(for: container)
        let used = layoutManager.usedRect(for: container).height
        let text = ceil(max(used, layoutManager.extraLineFragmentRect.height))
        let firstLine = layoutManager.numberOfGlyphs > 0 ? ceil(layoutManager.lineFragmentRect(forGlyphAt: 0, effectiveRange: nil).height) : text
        return (text + padding, min(text, firstLine) + padding)
    }
}
