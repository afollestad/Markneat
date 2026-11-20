import AppKit
import MarkneatKit

/// What the scroll benchmark (`Sources/MarkneatBenchmarks`) reads to time frames and catch layout artifacts. Behind an
/// SPI, so nothing else builds on it.
@_spi(Benchmarks)
public struct BlockListLayout {
    public struct Item {
        public let item: Int
        /// The block's view, and its slot: the view plus the gap above it.
        public let frame: CGRect
        public let slotTop: CGFloat
        public let isMeasured: Bool
        /// Identifies the view object, so a block remounted into another view between two frames shows up.
        public let view: ObjectIdentifier
    }

    public let visible: CGRect
    /// The canvas's height: the scroll limit, past which the view can't move to keep its place.
    public let documentHeight: CGFloat
    /// Where the first block's slot starts, and the last one's ends, in the canvas.
    public let contentTop: CGFloat
    public let contentBottom: CGFloat
    public let items: [Item]
    public let itemCount: Int
    public let measuredCount: Int
}

/// Running totals since the view was made.
@_spi(Benchmarks)
public struct BlockListStatistics {
    /// Views filled with a block, and blocks laid out on the main actor (fills and re-wraps).
    public internal(set) var mounts = 0
    public internal(set) var layouts = 0
    /// Whether a prefetch batch near the view is still measuring off the main actor.
    public internal(set) var prefetching = false
}

@_spi(Benchmarks)
extension BlockListView {
    /// Makes the view editable over `controller`, as `MarkdownEditorView` does, for the typing scenario.
    public func beginEditing(with controller: EditorController) {
        isEditable = true
        controller.attach(self)
    }

    /// Puts the caret at the end of the first paragraph on screen (with none, of the first table row's last cell),
    /// returning whether there was one.
    public func placeCaretInVisibleParagraph() -> Bool {
        guard let document else {
            return false
        }
        let visible = contentView.bounds
        let shown = mounted.sorted { $0.key < $1.key }.map(\.value).filter { block in
            block.view.frameInList.intersects(visible) && block.view.isEditable
        }
        // A table's row, its last cell's end, where a table fills the view.
        let paragraph = shown.first { document.leaves[$0.leaf].kind == .paragraph } ?? shown.first { $0.view.tableLook != nil }
        guard let paragraph else {
            return false
        }
        placeCaret(at: DocumentPosition(index: paragraph.leaf, offset: document.content(at: paragraph.leaf).length))
        return window?.firstResponder is TextBlockView
    }

    /// Types `text` at the caret, as a key press does.
    public func typeAtCaret(_ text: String) {
        guard let view = window?.firstResponder as? TextBlockView else {
            return
        }
        view.insertText(text, replacementRange: view.selectedRange())
    }

    /// ⌘↓ and ⌘↑ with nothing being typed: the canvas's scroll to the document's end and its start.
    public func pressScrollToEnd() {
        canvas.scrollToEndOfDocument(nil)
    }

    public func pressScrollToBeginning() {
        canvas.scrollToBeginningOfDocument(nil)
    }

    /// Presses Return at the caret.
    public func pressReturn() {
        (window?.firstResponder as? TextBlockView)?.doCommand(by: #selector(NSResponder.insertNewline(_:)))
    }

    public var statistics: BlockListStatistics {
        var statistics = counters
        // Only measuring near the view: an idle batch can wait a while, and isn't what settling a jump waits for.
        statistics.prefetching = prefetch != nil && !isIdlePrefetch
        return statistics
    }

    public func layoutSnapshot() -> BlockListLayout {
        let geometry = columnGeometry()
        let items = mounted.keys.sorted().compactMap { item -> BlockListLayout.Item? in
            guard let block = mounted[item] else {
                return nil
            }
            return BlockListLayout.Item(
                item: item,
                frame: block.view.frameInList,
                slotTop: geometry.top + CGFloat(index.y(ofItem: item)),
                isMeasured: index.isMeasured(item),
                view: ObjectIdentifier(block.view)
            )
        }
        var measured = 0
        for entry in index.entries where index.isMeasured(entry) {
            measured += 1
        }
        return BlockListLayout(
            visible: contentView.bounds,
            documentHeight: canvas.frame.height,
            contentTop: geometry.top,
            contentBottom: geometry.top + CGFloat(index.totalHeight),
            items: items,
            itemCount: index.count,
            measuredCount: measured
        )
    }
}
