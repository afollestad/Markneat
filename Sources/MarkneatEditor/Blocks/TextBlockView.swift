import AppKit
import MarkneatKit

/// One block's text: a TextKit 1 view over a small storage of its own, which `BlockListView` reuses from a pool as
/// blocks scroll in and out.
///
/// Typing edits its storage as any text view's, and `BlockListView` turns each change into a model edit; keys that
/// cross a block's edges (Return, Backspace at its start, the arrows at its first or last line) go to the list instead.
/// The built-in behaviors that would act on this block alone rather than the document are off: its own undo, the find
/// bar, Writing Tools, text substitutions, and completion; document-wide versions replace them. VoiceOver reads the
/// canvas's text over the whole document instead of this view (`BlockListCanvas+Accessibility.swift`).
final class TextBlockView: NSTextView, MarkdownEditorActions {
    private(set) var rendered: RenderedBlock?
    weak var list: BlockListView?
    /// The scroll view a code block's or a wide table's row's text sits in (`CodeBlockHost`), which this view lives in
    /// for good unless it took it in (`CodeBlockHost.adopt(_:)`); `nil` for any other block, a subview of the canvas.
    weak var host: CodeBlockHost?
    /// How wide the text is laid out, padding included: the block's width, or for code, which doesn't wrap, its longest
    /// line's, which its host scrolls across.
    private(set) var contentWidth: CGFloat = 0
    /// Whether the block is a paragraph or heading, whose text is inline content rather than plain text: line breaks and
    /// typed styles follow it (`TextBlockView+Typing.swift`).
    var isInline = false
    /// What the edit under way inserts, for `didChangeText` to settle its line breaks, and in place of how many
    /// characters, for bare links to follow (`InlineContent.followingTyping(typed:replacing:composed:)`).
    var pendingInsertion: NSRange?
    var pendingRemoval = 0
    /// The text a composition's marking, update, or commit puts in (nil for other edits): once committed, typed text
    /// however much it is (`landComposition(at:)`).
    var pendingComposedText: String?
    /// Where a composition's commit just put text other than what it replaced, for `insertText`: the rules it closes
    /// run, as an input method's commit or as a key typed when the app unmarked it; nil when it put back what it began
    /// over, which types nothing (`TextBlockView+Compositions.swift`).
    var landedComposition: NSRange?
    /// The modifiers of the key event being handled, which the command it binds to (`doCommand(by:)`) doesn't carry.
    var keyModifiers: NSEvent.ModifierFlags?
    /// Set while `unmarkText()` runs, which reports the composition's end once it's done.
    var isUnmarking = false
    /// Where a composition emptied this turn left the caret, until what it left is read back on the next turn of the run
    /// loop (`readBackEmptiedComposition()`); the block counts as composing meanwhile. An edit beginning there takes it up
    /// again (`resumesEmptiedComposition(at:)`).
    var emptiedCompositionEnd: Int?
    var awaitsReadBack: Bool {
        emptiedCompositionEnd != nil
    }
    /// The end of the selection that stays put as Shift-moves extend it: where the caret was when it began. The list
    /// reads it to carry a selection on into other blocks from the same place (`BlockListView.extendSelection`).
    var selectionAnchor: Int?
    /// What the composition under way carries when committed: the typing attributes where it began. AppKit gives a
    /// composition the attributes the first one in the view began with, after one ends uncommitted, which would split a
    /// span the text was composed in or add one it wasn't (`TextBlockView+Compositions.swift`).
    var compositionAttributes: [NSAttributedString.Key: Any]?
    /// The text a composition began over (a selection, or text the input method names to reconvert), as it was: put
    /// back as it was (Esc), it gets its own attributes back (`TextBlockView+Compositions.swift`).
    var textComposedOver: NSAttributedString?
    /// The text the composition under way took the place of as it began (a selection, text reconverted), which its commit
    /// replaces: AppKit takes it out of the view as it marks the composition, before the edit that lands it begins.
    var replacedByComposition = ""
    /// What typing at the caret takes once a mark that joined the character before it is in: what it would have taken
    /// had the mark not joined (a style turned off at the caret stays off), as the mark took that character's
    /// (`TextBlockView+Typing.swift`).
    var typingAfterJoining: [NSAttributedString.Key: Any]?
    /// A table row's columns and role, as its text is laid out now (`BlockListView+Tables.swift`); `nil` for other blocks.
    var tableLook: TableRowLook?
    /// The edit across a table row's cells just spliced (`spliceCells`), which AppKit can ask about again.
    var splicedEdit: (range: NSRange, replacement: String)?
    /// How many times the view's characters have changed, typed or shown anew: what's worked out from them holds while
    /// this does (`BlockListView+ShownOffsets.swift`).
    fileprivate(set) var textVersion = 0
    /// How many times the view's text has been laid out at a width (`layOut(width:)`): the same text lays out otherwise
    /// at another width, or once an image in it has loaded (`BlockListView+AccessibilityLines.swift`).
    private(set) var layoutVersion = 0
    /// Whether this is its table's last row, which draws the table's bottom edge.
    var isLastTableRow = false {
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

    /// The block's text starts here: inside its panel's padding, when it has one.
    override var textContainerOrigin: NSPoint {
        guard let rendered else {
            return .zero
        }
        return NSPoint(x: rendered.sidePadding, y: rendered.topPadding)
    }

    /// Shows `block`, laid out `width` points wide, and returns its height and the height of its first line. An
    /// `editable` block takes the caret and typing.
    func show(_ block: RenderedBlock, width: CGFloat, editable: Bool = false) -> (height: CGFloat, firstLine: CGFloat) {
        rendered = block
        tableLook = block.table
        // Each setter does AppKit work (drag types) even when nothing changes, and most mounts change nothing. Typing
        // attributes are settled per insertion (`TextBlockView+Typing.swift`).
        if isEditable != editable {
            isEditable = editable
        }
        if isSelectable != editable {
            isSelectable = editable
        }
        pendingInsertion = nil
        // The block with the caret keeps it where it was as it's shown again (a new text size), and so does the block the
        // keyboard last had, whose selection Find Next goes on from while the find bar has it, editable or not.
        let hasKeyboard = window?.firstResponder === self
        let selection = hasKeyboard || list?.keyboardBlock === self ? selectedRange() : nil
        textStorage?.setAttributedString(block.text)
        if let selection, editable || !hasKeyboard {
            let location = min(selection.location, block.text.length)
            setSelectedRange(NSRange(location: location, length: min(selection.length, block.text.length - location)))
        }
        drawsBackground = block.appearance == .panel
        backgroundColor = block.appearance == .panel ? .quaternarySystemFill : .clear
        CodeHighlighting.highlight(self)
        return layOut(width: width)
    }

    /// The block's frame in the list's canvas: its host's, for code.
    var frameInList: NSRect {
        host?.frame ?? frame
    }

    /// Lays the shown block out `width` points wide; the same calculation `BlockMeasurer` makes off the main actor.
    func layOut(width: CGFloat) -> (height: CGFloat, firstLine: CGFloat) {
        guard let rendered, let layoutManager, let textContainer else {
            return (0, 0)
        }
        list?.counters.layouts += 1
        layoutVersion += 1
        guard rendered.appearance != .tableDelimiter else {
            contentWidth = width
            return (0, 0)
        }
        var block = rendered
        block.table = tableLook
        let textWidth = BlockMeasurer.textWidth(of: block, in: width)
        if textContainer.size.width != textWidth {
            textContainer.size = NSSize(width: textWidth, height: CGFloat.greatestFiniteMagnitude)
        }
        layoutManager.ensureLayout(for: textContainer)
        if let tableLook {
            contentWidth = tableLook.layout.width
        } else {
            contentWidth = rendered.wraps ? width : Self.widestLine(in: layoutManager) + 2 * rendered.sidePadding
        }
        return BlockMeasurer.height(
            of: layoutManager,
            in: textContainer,
            padding: rendered.topPadding + rendered.bottomPadding,
            isTableRow: tableLook != nil,
            wraps: rendered.wraps
        )
    }

    /// How far the widest laid-out line reaches, by each line's own used rect: after an edit, `usedRect(for:)` reports
    /// the whole container's width, 10,000,000 points for code (`BlockMeasurer.unwrappedWidth`), so the block would
    /// scroll sideways into blank panel until shown again.
    private static func widestLine(in layoutManager: NSLayoutManager) -> CGFloat {
        var widest: CGFloat = 0
        layoutManager.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: layoutManager.numberOfGlyphs)) { _, used, _, _, _ in
            widest = max(widest, used.maxX)
        }
        return ceil(widest)
    }

    /// A divider's rule, across the middle of its line; a table row's grid (`drawTableGrid`).
    override func draw(_ dirtyRect: NSRect) {
        drawingOnlyThePrintedPage { super.draw(dirtyRect) }
        if rendered?.appearance == .divider {
            NSColor.separatorColor.setFill()
            NSRect(x: 0, y: bounds.midY.rounded(.down), width: bounds.width, height: 1).fill()
        }
        drawTableGrid()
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
        // Pooled, it's no longer the block the keyboard left, whichever it shows next.
        if let list, list.keyboardBlock === self {
            list.keepPlace(of: self)
            list.keyboardBlock = nil
        }
        if hasMarkedText() || awaitsReadBack {
            // The block is going, and its composition with it: nothing it commits is the document's.
            let owner = list
            list = nil
            emptiedCompositionEnd = nil
            if hasMarkedText() {
                unmarkText()
                inputContext?.discardMarkedText()
            }
            owner?.compositionDidChange(in: self)
        }
        rendered = nil
        contentWidth = 0
        isInline = false
        pendingInsertion = nil
        pendingComposedText = nil
        landedComposition = nil
        compositionAttributes = nil
        textComposedOver = nil
        replacedByComposition = ""
        typingAfterJoining = nil
        tableLook = nil
        isLastTableRow = false
        splicedEdit = nil
        isEditable = false
        isSelectable = false
        // A view a block drag dimmed shows its next block plainly.
        alphaValue = 1
        textStorage?.setAttributedString(NSAttributedString())
        layer?.contents = nil
    }

    /// Where the first line's baseline sits in the view, for the list marker beside it.
    var firstBaseline: CGFloat {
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
           list.openLink(at: offset, in: self) || list.followFootnote(at: offset, in: self) {
            return
        }
        if modifiers == .control, showsDocumentMenu(for: event) {
            return
        }
        guard isEditable else {
            (list?.canvas ?? superview)?.mouseDown(with: event)
            return
        }
        list?.caretMovedByHand()
        if let list, event.clickCount == 1, modifiers.isEmpty, !isOnSelection(event) {
            let extending = event.modifierFlags.contains(.shift), composing = hasMarkedText()
            let composedOver = composing ? characterIndex(under: event) : nil
            let carry = list.trackSelection(from: event, extending: extending)
            // A click (no drag) on a link shows its card, the keyboard staying here: found in the text the click saw.
            if !extending, let offset = composing ? composedOver.map(carry) : characterIndex(under: event) {
                list.clickedLink(in: self, at: offset)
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

    /// The selection's anchor (`selectionAnchor`), when it's still one of its ends; otherwise its start.
    var anchorLocation: Int {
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
        let range = selectedRange()
        if range.length == 0 {
            selectionAnchor = range.location
        }
        if window?.firstResponder === self {
            list?.selectionDidChange()
        } else if list?.keyboardBlock === self {
            // Selected into with the keyboard elsewhere (find collapsing it for a match), where it still shows.
            list?.shownSelectionDidChange()
        }
    }

    /// Plain text only for drags in and out (Copy and Paste go through the list, `BlockListView+Clipboard.swift`): rich
    /// text would bring fonts and links no semantic attribute stands for, which would look styled and save plain.
    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] {
        [.string]
    }

    override var writablePasteboardTypes: [NSPasteboard.PasteboardType] {
        [.string]
    }

    override func copy(_ sender: Any?) {
        list?.copySelection()
    }

    override func cut(_ sender: Any?) {
        list?.cutSelection()
    }

    override func paste(_ sender: Any?) {
        list?.paste(asPlainText: false)
    }

    override func pasteAsPlainText(_ sender: Any?) {
        list?.paste(asPlainText: true)
    }

    override func pasteAsRichText(_ sender: Any?) {
        list?.paste(asPlainText: false)
    }

    override func selectAll(_ sender: Any?) {
        list?.selectAll()
    }

    func selectBlock(_ sender: Any?) {
        list?.selectBlock()
    }

    func duplicate(_ sender: Any?) {
        list?.duplicateBlocks()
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

    /// Esc: a link's card or the find bar closes, or the block is selected whole (`BlockListView.escape(in:)`). An input
    /// method composing takes Esc first, to cancel the composition.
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
