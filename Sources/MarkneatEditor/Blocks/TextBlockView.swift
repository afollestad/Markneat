import AppKit
@_spi(Benchmarks) import MarkneatEditorCore
import MarkneatKit

/// One block's text: a TextKit 1 view over a small storage of its own, which `BlockListView` reuses from a pool as
/// blocks scroll in and out.
///
/// Typing edits its storage as any text view's, and `BlockListView` turns each change into a model edit; keys that
/// cross a block's edges (Return, Backspace at its start, the arrows at its first or last line) go to the list instead.
/// The built-in behaviors that would act on this block alone rather than the document are off: its own undo, the find
/// bar, Writing Tools, text substitutions, and completion; document-wide versions replace them. VoiceOver reads the
/// canvas's text over the whole document instead of this view (`BlockListCanvas+Accessibility.swift`).
final class TextBlockView: NSTextView, MarkdownEditorActions, PooledBlockView {
    package private(set) var rendered: RenderedBlock?
    weak var list: BlockListView?
    /// The scroll view a code block's or a wide table's row's text sits in (`CodeBlockHost`), which this view lives in
    /// for good unless it took it in (`CodeBlockHost.adopt(_:)`); `nil` for any other block, a subview of the canvas.
    weak var host: CodeBlockHost?
    /// How wide the text is laid out, padding included: the block's width, or for code, which doesn't wrap, its longest
    /// line's, which its host scrolls across.
    package private(set) var contentWidth: CGFloat = 0
    /// Whether the block is a paragraph or heading, whose text is inline content rather than plain text: line breaks and
    /// typed styles follow it (`TypingBlock.swift`).
    package var isInline = false
    /// The modifiers of the key event being handled, which the command it binds to (`doCommand(by:)`) doesn't carry.
    var keyModifiers: NSEvent.ModifierFlags?
    /// Set while the list is offered a Shift-move (`selectionEndIsUpstream(at:)`).
    var isExtending = false
    /// Whether AppKit's own ⇧↑ or ⇧↓ set the selection's upstream affinity, until the selection is next set.
    var lowerEndIsUpstream = false
    /// Set while `unmarkText()` runs, which reports the composition's end once it's done.
    package var isUnmarking = false
    package var selectionAnchor: Int? {
        didSet {
            anchorIsUnknownToView = true
        }
    }
    package private(set) var anchorIsUnknownToView = false
    /// Set while the text view is asked about a drag of images (`TextBlockView+Drops.swift`).
    var isAskedAboutImages = false
    /// Set while a move is tried on a caret and taken back (`location(_:movedBy:)`), which nothing else should hear of.
    var isTryingMove = false
    package var typing = TypingState()
    /// A table row's columns and role, as its text is laid out now (`BlockListEngine+Tables.swift`); `nil` for other blocks.
    package var tableLook: TableRowLook?
    package fileprivate(set) var textVersion = 0
    /// How many times the view's text has been laid out at a width (`layOut(width:)`): the same text lays out otherwise
    /// at another width, or once an image in it has loaded (`BlockListView+AccessibilityLines.swift`).
    private(set) var layoutVersion = 0
    /// Whether this is its table's last row, which draws the table's bottom edge.
    package var isLastTableRow = false {
        didSet {
            if isLastTableRow != oldValue {
                needsDisplay = true
            }
        }
    }

    init() {
        let storage = NSTextStorage()
        let layoutManager = BlockLayoutManager()
        let container = NSTextContainer(size: NSSize(width: 100, height: CGFloat.greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        container.widthTracksTextView = false
        layoutManager.addTextContainer(container)
        storage.addLayoutManager(layoutManager)
        super.init(frame: .zero, textContainer: container)
        storage.delegate = self
        isEditable = false
        isSelectable = false
        isRichText = true
        importsGraphics = false
        allowsUndo = false
        usesFindBar = false
        drawsBackground = false
        isVerticallyResizable = false
        isHorizontallyResizable = false
        textContainerInset = .zero
        writingToolsBehavior = .none
        isAutomaticSpellingCorrectionEnabled = false
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isAutomaticTextReplacementEnabled = false
        isContinuousSpellCheckingEnabled = false
        smartInsertDeleteEnabled = false
        usesFontPanel = false
        // Predictions and math results show as marked text, which would pass for a composition (pinned, kept from
        // reloads) and land in the file with the next commit of one.
        inlinePredictionType = .no
        mathExpressionCompletionType = .no
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    #if DEBUG
    override var shouldDrawInsertionPoint: Bool {
        !LocalEventMonitors.isLocked && super.shouldDrawInsertionPoint
    }
    #endif

    /// The block's text starts here: inside its panel's padding, when it has one.
    override var textContainerOrigin: NSPoint {
        guard let rendered else {
            return .zero
        }
        return NSPoint(x: rendered.sidePadding, y: rendered.topPadding)
    }

    /// Shows `block`, laid out `width` points wide, and returns its height and the height of its first line. An
    /// `editable` block takes the caret and typing.
    package func show(_ block: RenderedBlock, width: CGFloat, editable: Bool = false) -> (height: CGFloat, firstLine: CGFloat) {
        rendered = block
        tableLook = block.table
        // Each setter does AppKit work (drag types) even when nothing changes, and most mounts change nothing. Typing
        // attributes are settled per insertion (`TypingBlock.swift`).
        if isEditable != editable {
            isEditable = editable
        }
        if isSelectable != editable {
            isSelectable = editable
        }
        typing.pendingInsertion = nil
        // The block with the caret keeps it where it was as it's shown again (a new text size), and so does the block the
        // keyboard last had, whose selection Find Next goes on from while the find bar has it, editable or not.
        let hasKeyboard = window?.firstResponder === self
        let selection = hasKeyboard || list?.engine.keyboardBlock === self ? selectedRange() : nil
        textStorage?.setAttributedString(block.text)
        if let selection, editable || !hasKeyboard {
            let location = min(selection.location, block.text.length)
            setSelectedRange(NSRange(location: location, length: min(selection.length, block.text.length - location)))
        }
        isHidden = block.appearance == .frontMatterHeader
        return layOut(width: width)
    }

    /// The block's frame in the list's canvas: its host's, for code.
    package var frameInList: NSRect {
        host?.frame ?? frame
    }

    /// Lays the shown block out `width` points wide; the same calculation `BlockMeasurer` makes off the main actor.
    package func layOut(width: CGFloat) -> (height: CGFloat, firstLine: CGFloat) {
        guard let rendered, let layoutManager = layoutManager as? BlockTextLayoutManager, let textContainer else {
            return (0, 0)
        }
        list?.engine.counters.layouts += 1
        layoutVersion += 1
        var block = rendered
        block.table = tableLook
        let isHeader = rendered.appearance == .frontMatterHeader
        let laid = BlockMeasurer.layOut(
            block,
            in: layoutManager,
            container: textContainer,
            width: width,
            headerHeight: isHeader ? list?.engine.frontMatterHeaderHeight(width: width) ?? 0 : 0
        )
        contentWidth = laid.contentWidth
        return (laid.height, laid.firstLine)
    }

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        BlockPainter.drawBackground(of: rendered, table: tableLook, in: bounds)
    }

    /// A point more on each side: AppKit fills a selection out to the window's whole points, so text that sits between
    /// them would otherwise keep a line of it once it goes. Typing asks for empty areas too, which would grow into a
    /// redraw from the block's top.
    override func setNeedsDisplay(_ rect: NSRect, avoidAdditionalLayout flag: Bool) {
        super.setNeedsDisplay(rect.isEmpty ? rect : rect.insetBy(dx: -1, dy: -1), avoidAdditionalLayout: flag)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        BlockPainter.drawForeground(of: rendered, table: tableLook, isLastTableRow: isLastTableRow, in: bounds)
    }

    /// In a code block, the caret kept in view moves the block sideways (its host is the nearest scroller) and then the
    /// list up or down, as typing on past a long block's last visible line needs.
    override func scrollToVisible(_ rect: NSRect) -> Bool {
        let scrolled = super.scrollToVisible(rect)
        guard let host else {
            return scrolled
        }
        return host.scrollToVisible(host.convert(rect, from: self)) || scrolled
    }

    /// Lets go of the text and the drawn layer's bitmap, as the view goes back to the pool: a block's backing store is
    /// its width times its height at the screen's scale, and a pool of them would outweigh the document.
    func clear() {
        if hasMarkedText() || awaitsReadBack {
            // The block is going, and its composition with it: nothing it commits is the document's.
            let owner = list
            list = nil
            typing.emptiedCompositionEnd = nil
            if hasMarkedText() {
                unmarkText()
                inputContext?.discardMarkedText()
            }
            owner?.engine.compositionDidChange(in: self)
        }
        rendered = nil
        contentWidth = 0
        isInline = false
        typing = TypingState()
        tableLook = nil
        isLastTableRow = false
        isEditable = false
        isSelectable = false
        // A view a block drag dimmed shows its next block plainly.
        alphaValue = 1
        textStorage?.setAttributedString(NSAttributedString())
        layer?.contents = nil
    }

    /// Where the first line's baseline sits in the view, for the list marker beside it.
    package var firstBaseline: CGFloat {
        guard let layoutManager, layoutManager.numberOfGlyphs > 0 else {
            let font = (typingAttributes[.font] as? NSFont) ?? NSFont.systemFont(ofSize: NSFont.systemFontSize)
            return textContainerOrigin.y + font.ascender
        }
        let fragment = layoutManager.lineFragmentRect(forGlyphAt: 0, effectiveRange: nil)
        return textContainerOrigin.y + fragment.minY + layoutManager.location(forGlyphAt: 0).y
    }

    /// A plain click places the caret, and a drag from it selects, across blocks too (`BlockListView.trackSelection`);
    /// a double or modified click, or a press on the selection (to drag it), stays the text view's own. A click in a
    /// block that doesn't take typing goes to the list's canvas, which selects from there.
    override func mouseDown(with event: NSEvent) {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control])
        // ⌘-click opens a link, or goes between a footnote's marker and its note, wherever its text is, editable or not.
        if modifiers == .command, let list, let offset = characterIndex(under: event),
           list.engine.openLink(at: offset, in: self) || list.followFootnote(at: offset, in: self) {
            return
        }
        if modifiers == .control, showsDocumentMenu(for: event) {
            return
        }
        guard isEditable else {
            (list?.canvas ?? superview)?.mouseDown(with: event)
            return
        }
        list?.engine.caretMovedByHand()
        if let list, event.clickCount == 1, modifiers.isEmpty, !isOnSelection(event) {
            let extending = event.modifierFlags.contains(.shift), composing = hasMarkedText()
            let composedOver = composing ? characterIndex(under: event) : nil
            let carry = list.trackSelection(from: event, extending: extending)
            // A click (no drag) on a link shows its card, the keyboard staying here: found in the text the click saw.
            if !extending, let offset = composing ? composedOver.map(carry) : characterIndex(under: event) {
                list.engine.clickedLink(in: self, at: offset)
            }
            return
        }
        // Not this click's to extend from, nor the next one's.
        list?.shiftClickAnchor = nil
        super.mouseDown(with: event)
    }

    /// Whether `event` is a press on this view's own selection, which drags it.
    private func isOnSelection(_ event: NSEvent) -> Bool {
        let range = selectedRange()
        // Dragged, text across a table row's cells would leave its breaks behind or take them along.
        guard window?.firstResponder === self, range.length > 0, !crossesCells(range), let layoutManager, let textContainer else {
            return false
        }
        var point = convert(event.locationInWindow, from: nil)
        point.x -= textContainerOrigin.x
        point.y -= textContainerOrigin.y
        let glyphs = layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        var hit = false
        layoutManager.enumerateEnclosingRects(
            forGlyphRange: glyphs,
            withinSelectedGlyphRange: glyphs,
            in: textContainer
        ) { rect, stop in
            if rect.contains(point) {
                hit = true
                stop.pointee = true
            }
        }
        return hit
    }

    package var anchorLocation: Int {
        let range = selectedRange()
        if let anchor = selectionAnchor, anchor == range.location || anchor == NSMaxRange(range) {
            return anchor
        }
        return range.location
    }

    /// Taking the keyboard ends the list's own selection, as a click elsewhere in a text view ends its selection.
    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        if became {
            list?.blockDidTakeKeyboard(self)
        }
        return became
    }

    override func keyDown(with event: NSEvent) {
        keyModifiers = event.modifierFlags
        defer { keyModifiers = nil }
        super.keyDown(with: event)
    }

    /// None: the text system files its own typing undo with whatever manager a text view reports, whatever
    /// `allowsUndo` says, and undoing that would replay edits against whatever block the view shows by then. Edit ▸
    /// Undo reaches the document's history (`EditHistory`) through `undo(_:)` and `redo(_:)` instead.
    override var undoManager: UndoManager? {
        nil
    }

    @objc func undo(_ sender: Any?) {
        list?.undo()
    }

    @objc func redo(_ sender: Any?) {
        list?.redo()
    }

    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(showWritingTools(_:)) {
            return list?.offersWritingTools ?? false
        }
        return list?.validateUndo(item) ?? list?.validateEditItem(item, inBlock: true) ?? super.validateUserInterfaceItem(item)
    }

    /// One selection at a time: an edit across several would reach the model as one block's change. A caret is the
    /// anchor of whatever Shift-moves select from it.
    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        var ranges = Array(ranges.prefix(1))
        if tableLook != nil, let range = ranges.first?.rangeValue {
            ranges = [NSValue(range: cellSelection(range))]
        }
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
        guard !isTryingMove else {
            return
        }
        lowerEndIsUpstream = false
        let range = selectedRange()
        if range.length == 0 {
            selectionAnchor = range.location
        }
        anchorIsUnknownToView = false
        if window?.firstResponder === self {
            list?.selectionDidChange()
        } else if list?.engine.keyboardBlock === self {
            // Selected into with the keyboard elsewhere (find collapsing it for a match), where it still shows.
            list?.shownSelectionDidChange()
        }
    }

    /// Plain text only for drags in and out (Copy and Paste go through `BlockListEngine+Clipboard.swift`): rich
    /// text would bring fonts and links no semantic attribute stands for, which would look styled and save plain. By its
    /// old name, the only one `NSTextView` takes a drag for: with `.string` alone it refuses every drop.
    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] {
        [NSPasteboard.PasteboardType("NSStringPboardType")]
    }

    override var writablePasteboardTypes: [NSPasteboard.PasteboardType] {
        [.string]
    }

    override func copy(_ sender: Any?) {
        list?.engine.copySelection()
    }

    override func cut(_ sender: Any?) {
        list?.engine.cutSelection()
    }

    override func paste(_ sender: Any?) {
        list?.engine.paste(asPlainText: false)
    }

    override func pasteAsPlainText(_ sender: Any?) {
        list?.engine.paste(asPlainText: true)
    }

    override func pasteAsRichText(_ sender: Any?) {
        list?.engine.paste(asPlainText: false)
    }

    override func selectAll(_ sender: Any?) {
        list?.selectAll()
    }

    func selectBlock(_ sender: Any?) {
        list?.engine.selectBlock()
    }

    func duplicate(_ sender: Any?) {
        list?.engine.duplicateBlocks()
    }

    override func performTextFinderAction(_ sender: Any?) {
        list?.performFindAction(sender)
    }

    override func performFindPanelAction(_ sender: Any?) {
        list?.performFindAction(sender)
    }

    /// The selection as plain text, with an image or a footnote marker as its Markdown and a hard break as a line ending,
    /// for a drag: an image's character alone would paste as nothing, and a hard break's as a stray U+2028. (A service
    /// reads the document's, `BlockListView.servicesText()`, alike.)
    override func writeSelection(to pboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        guard type == .string, let storage = textStorage else {
            return super.writeSelection(to: pboard, type: type)
        }
        let string = storage.string as NSString
        var text = ""
        storage.enumerateAttributes(in: selectedRange()) { attributes, range, _ in
            let standIn = attributes.lazy.compactMap { key, value -> String? in
                guard SemanticAttributes.isSpanKey(key), let token = value as? SpanToken else {
                    return nil
                }
                return MarkdownSerializer.markdown(ofStandIn: token.style)
            }.first
            if let standIn {
                text += standIn
            } else if attributes[SemanticAttributes.placeholder] == nil {
                text += string.substring(with: range).replacingOccurrences(of: "\u{2028}", with: "\n")
            }
        }
        pboard.clearContents()
        return pboard.setString(text, forType: .string)
    }

    /// Esc (`BlockListView.escape(in:)`). An input method composing takes Esc first, to cancel the composition.
    override func cancelOperation(_ sender: Any?) {
        list?.escape(in: self)
    }

    override func complete(_ sender: Any?) {}
}

extension TextBlockView: NSTextStorageDelegate {
    /// Called as edits are processed, on the main thread: the view's storage is edited only there.
    nonisolated func textStorage(
        _ textStorage: NSTextStorage,
        didProcessEditing editedMask: NSTextStorageEditActions,
        range editedRange: NSRange,
        changeInLength delta: Int
    ) {
        guard editedMask.contains(.editedCharacters) else {
            return
        }
        MainActor.assumeIsolated {
            textVersion += 1
        }
    }
}
