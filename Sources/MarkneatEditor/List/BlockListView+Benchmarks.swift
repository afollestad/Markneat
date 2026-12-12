import AppKit
@_spi(Benchmarks) import MarkneatEditorCore
import MarkneatKit

/// What the scroll benchmark (`Sources/MarkneatBenchmarks`) reads to time frames and catch layout artifacts. Behind an
/// SPI, so nothing else builds on it.
@_spi(Benchmarks)
public struct BlockListLayout {
    public struct Item {
        public let item: Int
        /// The block's view, and its slot: the view plus the gap above it, by the index's exact heights, where the view's
        /// frame is snapped to the pixel grid.
        public let frame: CGRect
        public let slotTop: CGFloat
        public let slotBottom: CGFloat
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

@_spi(Benchmarks)
extension BlockListView {
    /// Makes the view editable over `controller`, as `MarkdownEditorView` does, for typing and commands, checking spelling
    /// as the app does by default.
    public func beginEditing(with controller: EditorController) {
        isEditable = true
        controller.attach(engine)
        checkText(spelling: true, grammar: false)
    }

    /// Puts the caret at the end of the first paragraph on screen (with none, of the first table row's last cell),
    /// returning whether there was one.
    public func placeCaretInVisibleParagraph() -> Bool {
        guard let document = engine.document else {
            return false
        }
        let visible = contentView.bounds
        let shown = engine.mounted.sorted { $0.key < $1.key }.map(\.value).filter { block in
            block.view.textBlock.frameInList.intersects(visible) && block.view.textBlock.isEditable
        }
        // A table's row, its last cell's end, where a table fills the view.
        let paragraph = shown.first { document.leaves[$0.leaf].kind == .paragraph } ?? shown.first { $0.view.textBlock.tableLook != nil }
        guard let paragraph else {
            return false
        }
        engine.placeCaret(at: DocumentPosition(index: paragraph.leaf, offset: document.content(at: paragraph.leaf).length))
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

    /// Presses Backspace at the caret.
    public func pressBackspace() {
        (window?.firstResponder as? TextBlockView)?.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
    }

    /// Puts the caret `offset` into `leaf` (at most its end), scrolled into view, returning whether a block took it.
    public func placeCaret(inLeaf leaf: Int, offset: Int) -> Bool {
        guard let document = engine.document, leaf < document.leaves.count else {
            return false
        }
        engine.placeCaret(at: DocumentPosition(index: leaf, offset: min(offset, document.content(at: leaf).length)))
        return window?.firstResponder is TextBlockView
    }

    /// ⌘A, as the view with the keyboard takes it.
    public func pressSelectAll() {
        _ = window?.firstResponder?.tryToPerform(#selector(NSResponder.selectAll(_:)), with: nil)
    }

    /// A Format menu item over the selection: what its tag reaches through the view with the keyboard.
    public func pressFormat(_ format: InlineFormat) {
        engine.formatInline(format)
    }

    public func pressBlockStyle(_ style: BlockStyle) {
        engine.applyBlockStyle(style)
    }

    /// ⌘C, onto `pasteboard` instead of the system's, which the view puts copies on from then on.
    public func pressCopy(onto pasteboard: NSPasteboard) {
        self.pasteboard = pasteboard
        _ = window?.firstResponder?.tryToPerform(#selector(NSText.copy(_:)), with: nil)
    }

    /// ⌘V, from `pasteboard` instead of the system's, which the view reads pastes from from then on.
    public func pressPaste(from pasteboard: NSPasteboard) {
        self.pasteboard = pasteboard
        _ = window?.firstResponder?.tryToPerform(#selector(NSText.paste(_:)), with: nil)
    }

    /// Every match for `target` in the text find searches, block by block, as the find bar finds them.
    public func findMatches(of target: String) -> [NSRange] {
        guard let document = engine.document else {
            return []
        }
        let text = DocumentText(document)
        var matches: [NSRange] = []
        for leaf in 0..<document.leaves.count {
            let start = text.start(ofLeaf: leaf)
            let string = text.text(ofLeaf: leaf) as NSString
            var rest = NSRange(location: 0, length: string.length)
            while case let found = string.range(of: target, options: .literal, range: rest), found.location != NSNotFound {
                matches.append(NSRange(location: start + found.location, length: found.length))
                rest = NSRange(location: NSMaxRange(found), length: string.length - NSMaxRange(found))
            }
        }
        return matches
    }

    /// Replace All over `matches`, as AppKit hands them to the find client: asked about together, each replaced, the
    /// last first, then done.
    public func replaceAll(_ matches: [NSRange], with replacement: String) {
        guard findClient.shouldReplaceCharacters(inRanges: matches.map { NSValue(range: $0) }, with: matches.map { _ in replacement }) else {
            return
        }
        for match in matches.reversed() {
            findClient.replaceCharacters(in: match, with: replacement)
        }
        findClient.didReplaceCharacters()
    }

    /// A block taken by its handle (`pressHandle(ofLeaf:)`), as a press past the drag threshold takes it.
    public struct HandleDrag {
        let unit: MoveUnit
        let facts: DragFacts
        let startX: CGFloat
    }

    /// Takes leaf `leaf`'s block by its handle, as `trackHandle` does once the pointer has moved, or `nil` with no
    /// document or no such leaf.
    public func pressHandle(ofLeaf leaf: Int) -> HandleDrag? {
        guard let document = engine.document, leaf < document.leaves.count else {
            return nil
        }
        let unit = document.moveUnit(at: leaf)
        beginDragging(unit)
        return HandleDrag(unit: unit, facts: document.dragFacts(for: unit), startX: engine.columnGeometry().leading)
    }

    /// A step of `drag`, the pointer `fraction` of the way down the document, where scrolling past the view's edge takes
    /// it: returns whether there's somewhere to drop.
    public func dragHandle(_ drag: HandleDrag, toFraction fraction: Double) -> Bool {
        let geometry = engine.columnGeometry()
        let point = NSPoint(x: drag.startX, y: geometry.top + CGFloat(engine.index.totalHeight * fraction))
        return dragStep(drag.unit, to: point, startX: drag.startX, facts: drag.facts) != nil
    }

    /// Lets go of a handle drag without dropping.
    public func releaseHandle() {
        endDragging()
    }

    /// The document as the view has it now, edits included.
    public var shownDocument: MarkdownDocument? {
        engine.document
    }

    public var statistics: BlockListStatistics {
        var statistics = engine.counters
        // Only measuring near the view: an idle batch can wait a while, and isn't what settling a jump waits for.
        statistics.prefetching = engine.prefetch != nil && !engine.isIdlePrefetch
        return statistics
    }

    public func layoutSnapshot() -> BlockListLayout {
        let geometry = engine.columnGeometry()
        let items = engine.mounted.keys.sorted().compactMap { item -> BlockListLayout.Item? in
            guard let block = engine.mounted[item] else {
                return nil
            }
            return BlockListLayout.Item(
                item: item,
                frame: block.view.textBlock.frameInList,
                slotTop: geometry.top + CGFloat(engine.index.y(ofItem: item)),
                slotBottom: geometry.top + CGFloat(engine.index.y(ofItem: item) + engine.index.height(ofItem: item)),
                isMeasured: engine.index.isMeasured(item),
                view: ObjectIdentifier(block.view.textBlock)
            )
        }
        var measured = 0
        for entry in engine.index.entries where engine.index.isMeasured(entry) {
            measured += 1
        }
        return BlockListLayout(
            visible: contentView.bounds,
            documentHeight: canvas.frame.height,
            contentTop: geometry.top,
            contentBottom: geometry.top + CGFloat(engine.index.totalHeight),
            items: items,
            itemCount: engine.index.count,
            measuredCount: measured
        )
    }
}
