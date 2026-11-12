import AppKit
import MarkneatKit

/// One block's text: a TextKit 1 view over a small storage of its own, which `BlockListView` reuses from a pool as
/// blocks scroll in and out.
///
/// Typing edits its storage as any text view's, and `BlockListView` turns each change into a model edit; keys that
/// cross a block's edges (Return, Backspace at its start, the arrows at its first or last line) go to the list instead.
/// The built-in behaviors that would act on this block alone rather than the document are off: its own undo, the find
/// bar, Writing Tools, text substitutions, and completion; document-wide versions replace them. VoiceOver reads each
/// mounted block as text, in document order (`BlockListCanvas`), until a document-wide element replaces them.
final class TextBlockView: NSTextView {
    private(set) var rendered: RenderedBlock?
    weak var list: BlockListView?
    /// Whether the block is a paragraph or heading, whose text is inline content rather than plain text: line breaks and
    /// typed styles follow it (`TextBlockView+Typing.swift`).
    var isInline = false
    /// What the edit under way inserts, for `didChangeText` to settle its line breaks.
    var pendingInsertion: NSRange?
    /// The modifiers of the key event being handled, which the command it binds to (`doCommand(by:)`) doesn't carry.
    private var keyModifiers: NSEvent.ModifierFlags?
    /// Set while `unmarkText()` runs, which reports the composition's end once it's done.
    var isUnmarking = false
    /// What the composition under way carries when committed: the typing attributes where it began. AppKit gives a
    /// composition the attributes the first one in the view began with, after one ends uncommitted, which would split a
    /// span the text was composed in or add one it wasn't (`TextBlockView+Typing.swift`).
    var compositionAttributes: [NSAttributedString.Key: Any]?

    init() {
        let storage = NSTextStorage()
        let layoutManager = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: 100, height: CGFloat.greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        container.widthTracksTextView = false
        layoutManager.addTextContainer(container)
        storage.addLayoutManager(layoutManager)
        super.init(frame: .zero, textContainer: container)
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
        // Each setter does AppKit work (drag types) even when nothing changes, and most mounts change nothing. Typing
        // attributes are settled per insertion (`TextBlockView+Typing.swift`).
        if isEditable != editable {
            isEditable = editable
        }
        if isSelectable != editable {
            isSelectable = editable
        }
        pendingInsertion = nil
        // The block with the caret keeps it where it was as it's shown again (a new text size).
        let selection = window?.firstResponder === self ? selectedRange() : nil
        textStorage?.setAttributedString(block.text)
        if let selection, editable {
            let location = min(selection.location, block.text.length)
            setSelectedRange(NSRange(location: location, length: min(selection.length, block.text.length - location)))
        }
        drawsBackground = block.appearance == .panel
        backgroundColor = block.appearance == .panel ? .quaternarySystemFill : .clear
        return layOut(width: width)
    }

    /// Lays the shown block out `width` points wide; the same calculation `BlockMeasurer` makes off the main actor.
    func layOut(width: CGFloat) -> (height: CGFloat, firstLine: CGFloat) {
        guard let rendered, let layoutManager, let textContainer else {
            return (0, 0)
        }
        textContainer.size = NSSize(width: max(width - 2 * rendered.sidePadding, 1), height: CGFloat.greatestFiniteMagnitude)
        layoutManager.ensureLayout(for: textContainer)
        return BlockMeasurer.height(of: layoutManager, in: textContainer, padding: rendered.topPadding + rendered.bottomPadding)
    }

    /// Lets go of the text and the drawn layer's bitmap, as the view goes back to the pool: a block's backing store is
    /// its width times its height at the screen's scale, and a pool of them would outweigh the document.
    func clear() {
        if hasMarkedText() {
            // The block is going, and its composition with it: nothing it commits is the document's.
            let owner = list
            list = nil
            unmarkText()
            inputContext?.discardMarkedText()
            owner?.compositionDidChange(in: self)
        }
        rendered = nil
        isInline = false
        pendingInsertion = nil
        compositionAttributes = nil
        isEditable = false
        isSelectable = false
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

    /// A click places the caret in a block that takes typing; one that doesn't goes to the list's canvas, which takes
    /// the keyboard for scrolling.
    override func mouseDown(with event: NSEvent) {
        guard isEditable else {
            superview?.mouseDown(with: event)
            return
        }
        list?.caretMovedByHand()
        super.mouseDown(with: event)
    }

    /// A composition is committed as the keyboard leaves (a click in another block, the canvas): AppKit leaves it marked
    /// in a text view that loses the keyboard to another, where no key reaches it again, so it would never land in the
    /// document, and the app would hold autosave and reloads for it (`compositionDidChange`) until the next flush.
    override func resignFirstResponder() -> Bool {
        if hasMarkedText() {
            unmarkText()
            // The input method lets go of it too, or it would send it again with the next key.
            inputContext?.discardMarkedText()
        }
        return super.resignFirstResponder()
    }

    override func keyDown(with event: NSEvent) {
        keyModifiers = event.modifierFlags
        defer { keyModifiers = nil }
        super.keyDown(with: event)
    }

    override func doCommand(by selector: Selector) {
        // macOS binds ⇧Return to `insertNewline:`, as it does Return; in a paragraph or heading it's a line break within
        // the block, the command ⌃Return gives, and taken the same way (a composition lands first), not a new block.
        if selector == #selector(insertNewline(_:)), isInline, keyModifiers?.contains(.shift) == true {
            doCommand(by: #selector(insertLineBreak(_:)))
            return
        }
        if list?.perform(selector, in: self) == true {
            return
        }
        super.doCommand(by: selector)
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
        list?.validateUndo(item) ?? super.validateUserInterfaceItem(item)
    }

    /// One selection at a time: an edit across several would reach the model as one block's change.
    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        super.setSelectedRanges(Array(ranges.prefix(1)), affinity: affinity, stillSelecting: stillSelecting)
    }

    /// Plain text only, until the document-wide paste: rich text would bring fonts and links no semantic attribute
    /// stands for, which would look styled and save plain.
    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] {
        [.string]
    }

    override var writablePasteboardTypes: [NSPasteboard.PasteboardType] {
        [.string]
    }

    /// The selection as plain text, with an image as its Markdown and a hard break as a line ending, until the
    /// document-wide copy: an image's character alone would paste as nothing, and a hard break's as a stray U+2028.
    override func writeSelection(to pboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        guard type == .string, let storage = textStorage else {
            return super.writeSelection(to: pboard, type: type)
        }
        let string = storage.string as NSString
        var text = ""
        storage.enumerateAttributes(in: selectedRange()) { attributes, range, _ in
            let image = attributes.lazy.compactMap { key, value -> ImageSpec? in
                guard SemanticAttributes.isSpanKey(key), let token = value as? SpanToken, case .image(let spec) = token.style else {
                    return nil
                }
                return spec
            }.first
            if let image {
                text += MarkdownSerializer.markdown(of: image)
            } else if attributes[SemanticAttributes.placeholder] == nil {
                text += string.substring(with: range).replacingOccurrences(of: "\u{2028}", with: "\n")
            }
        }
        pboard.clearContents()
        return pboard.setString(text, forType: .string)
    }

    override func cancelOperation(_ sender: Any?) {}

    override func complete(_ sender: Any?) {}
}

/// Spare block views, so scrolling reuses the few a screen holds instead of making one per block.
final class BlockViewPool {
    /// Enough for the churn of a fast scroll; the views on screen stay mounted, not spare. Beyond it, the oldest spare
    /// is let go.
    static let capacity = 60

    private var spare: [TextBlockView] = []

    var spareCount: Int { spare.count }

    func dequeue() -> TextBlockView {
        if let view = spare.popLast() {
            view.isHidden = false
            return view
        }
        return TextBlockView()
    }

    /// Keeps `view` as a spare. A full pool lets its oldest spare go, out of the window on the next turn of the main
    /// actor: a view pooled in this event can be the one AppKit is still handling a key in (Return splitting its
    /// block, then scrolling far enough to pool a screenful more), which mustn't be freed mid-event.
    func enqueue(_ view: TextBlockView) {
        view.isHidden = true
        view.clear()
        spare.append(view)
        if spare.count > Self.capacity {
            let evicted = spare.removeFirst()
            Task { @MainActor in
                evicted.removeFromSuperview()
            }
        }
    }
}
