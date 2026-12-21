import AppKit
import MarkneatEditorCore
import MarkneatKit

/// The list's document view: it holds the mounted block views and draws their container chrome (quote bars and list
/// markers) beside them, so a quote's bar runs unbroken through the gaps between its blocks, and the list's selection
/// behind them (`SelectionOverlay`), holding the keyboard for it.
final class BlockListCanvas: NSView, NSUserInterfaceValidations, MarkdownEditorActions {
    weak var list: BlockListView?
    var chrome: [BlockChrome] = [] {
        didSet {
            if chrome != oldValue {
                needsDisplay = true
            }
        }
    }
    var highlight: SelectionHighlight = .none {
        didSet {
            if highlight != oldValue {
                for rect in oldValue.rects + highlight.rects {
                    setNeedsDisplay(rect.insetBy(dx: -1, dy: -1))
                }
            }
        }
    }
    /// Incremental search's matches on screen, outlined as the finder outlines them in a text view.
    var findHighlights: [NSRect] = [] {
        didSet {
            if findHighlights != oldValue {
                for rect in oldValue + findHighlights {
                    setNeedsDisplay(rect.insetBy(dx: -4, dy: -4))
                }
            }
        }
    }
    /// The handle of the block under the pointer (`BlockListEngine+Moves.swift`).
    var handle: BlockHandle? {
        didSet {
            if handle != oldValue {
                for rect in [oldValue?.rect, handle?.rect].compactMap(\.self) {
                    setNeedsDisplay(rect.insetBy(dx: -2, dy: -2))
                }
                if handle?.rect != oldValue?.rect {
                    window?.invalidateCursorRects(for: self)
                }
            }
        }
    }
    /// The line where the blocks a handle drags would drop.
    var dropIndicator: NSRect? {
        didSet {
            if dropIndicator != oldValue {
                for rect in [oldValue, dropIndicator].compactMap(\.self) {
                    setNeedsDisplay(rect.insetBy(dx: -6, dy: -6))
                }
            }
        }
    }
    /// Where the pointer is over the canvas, in the window, so the handle follows the blocks as they scroll under it.
    var pointerInWindow: NSPoint?
    /// The key event being handled, whose modifiers a key over the list's selection hands on to the caret's block with
    /// its command (`TextBlockView.doCommand(by:modifiers:)`).
    private(set) var keyEvent: NSEvent?
    var hoverArea: NSTrackingArea?

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
    /// The document takes the keyboard when clicked, so the scroll keys move through it.
    override var acceptsFirstResponder: Bool { true }

    /// A click below the last block puts the caret there (`BlockListEngine.clickedBelowLastBlock()`); anywhere else,
    /// as in a block that doesn't take typing, starts a selection from the nearest place (`trackSelection`), or takes
    /// the keyboard for scrolling unless a block has it.
    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let list else {
            return
        }
        // The handle under the press, even with no move before it to show one (the click that made the window key).
        list.engine.updateHandle(at: point)
        if let handle, handle.rect.insetBy(dx: -2, dy: -2).contains(point) {
            list.trackHandle(from: event, leaf: handle.leaf)
            return
        }
        if list.isEditable, let box = checkbox(at: point) {
            list.engine.toggleTask(atLeaf: box.leaf, depth: box.depth)
            return
        }
        if list.isEditable, point.y > list.engine.contentBottom, !event.modifierFlags.contains(.shift) {
            list.engine.clickedBelowLastBlock()
            return
        }
        let modifiers = event.modifierFlags.intersection([.command, .option, .control])
        // A repeat press keeps the caret the first one placed: taken by the canvas, typing would go nowhere.
        let keepsCaret = event.clickCount > 1 && modifiers.isEmpty && (window?.firstResponder as? TextBlockView)?.list === list
        if event.clickCount == 1, modifiers.isEmpty, list.engine.document != nil {
            list.trackSelection(from: event, extending: event.modifierFlags.contains(.shift))
        } else if !keepsCaret {
            window?.makeFirstResponder(self)
        }
    }

    override func becomeFirstResponder() -> Bool {
        list?.engine.closeOverlays()
        list?.keyboardWillMove(to: self)
        highlightNeedsDisplay()
        return super.becomeFirstResponder()
    }

    override func resignFirstResponder() -> Bool {
        highlightNeedsDisplay()
        return super.resignFirstResponder()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // The highlight follows the window's key state: dimmed while the window isn't key.
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
            NotificationCenter.default.removeObserver(self, name: name, object: nil)
        }
        guard let window else {
            return
        }
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(windowKeyStateChanged), name: name, object: window)
        }
    }

    @objc private func windowKeyStateChanged(_ notification: Notification) {
        highlightNeedsDisplay()
        if notification.name == NSWindow.didResignKeyNotification {
            // A changed value left in a header input holds the file's saves until it lands (`BlockListEngine.frontMatterHoldsValue`).
            list?.engine.commitFrontMatterValue()
        }
    }

    private func highlightNeedsDisplay() {
        for rect in highlight.rects {
            setNeedsDisplay(rect.insetBy(dx: -1, dy: -1))
        }
    }

    /// The document's undo, for Edit ▸ Undo while the canvas has the keyboard.
    override var undoManager: UndoManager? {
        list?.controller?.undoManager ?? super.undoManager
    }

    @objc func undo(_ sender: Any?) {
        list?.undo()
    }

    @objc func redo(_ sender: Any?) {
        list?.redo()
    }

    func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        list?.validateUndo(item) ?? list?.validateEditItem(item, inBlock: false) ?? true
    }

    @objc func copy(_ sender: Any?) {
        list?.engine.copySelection()
    }

    @objc func cut(_ sender: Any?) {
        list?.engine.cutSelection()
    }

    @objc func paste(_ sender: Any?) {
        list?.engine.paste(asPlainText: false)
    }

    @objc func pasteAsPlainText(_ sender: Any?) {
        list?.engine.paste(asPlainText: true)
    }

    @objc func pasteAsRichText(_ sender: Any?) {
        list?.engine.paste(asPlainText: false)
    }

    @objc func delete(_ sender: Any?) {
        list?.engine.deleteSelected()
    }

    func selectBlock(_ sender: Any?) {
        list?.engine.selectBlock()
    }

    func duplicate(_ sender: Any?) {
        list?.engine.duplicateBlocks()
    }

    func indentListItem(_ sender: Any?) {
        list?.engine.shiftSelectedItems(outward: false)
    }

    func outdentListItem(_ sender: Any?) {
        list?.engine.shiftSelectedItems(outward: true)
    }

    func moveBlockUp(_ sender: Any?) {
        list?.engine.moveBlock(down: false)
    }

    func moveBlockDown(_ sender: Any?) {
        list?.engine.moveBlock(down: true)
    }

    func exitCodeBlock(_ sender: Any?) {
        list?.engine.exitCodeBlock()
    }

    func formatInline(_ sender: Any?) {
        list?.performFormatInline(sender)
    }

    func applyBlockStyle(_ sender: Any?) {
        list?.performBlockStyle(sender)
    }

    func insertBlock(_ sender: Any?) {
        list?.performInsert(sender)
    }

    func editLink(_ sender: Any?) {
        list?.engine.editLink()
    }

    func tableCommand(_ sender: Any?) {
        list?.performTableCommand(sender)
    }

    func editSketch(_ sender: Any?) {
        list?.performEditSketch(sender)
    }

    /// While the canvas has the keyboard (a selection across blocks, whole blocks), its menu is the Format and Insert
    /// items, the clipboard's, and Writing Tools'.
    override func menu(for event: NSEvent) -> NSMenu? {
        guard list?.engine.selection != nil || list?.engine.blockSelection != nil else {
            return nil
        }
        let menu = NSMenu()
        for item in list?.controller?.contextMenuItems?() ?? [] {
            menu.addItem(item)
        }
        if let sketch = list?.editSketchItem(for: event) {
            menu.addItem(sketch)
        }
        if !menu.items.isEmpty {
            menu.addItem(.separator())
        }
        menu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        menu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        menu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        list?.addWritingToolsItems(to: menu)
        return menu
    }

    override func selectAll(_ sender: Any?) {
        list?.selectAll()
    }

    override func performTextFinderAction(_ sender: Any?) {
        list?.performFindAction(sender)
    }

    @objc func performFindPanelAction(_ sender: Any?) {
        list?.performFindAction(sender)
    }

    override func keyDown(with event: NSEvent) {
        keyEvent = event
        defer { keyEvent = nil }
        interpretKeyEvents([event])
    }

    /// Keys act on the list's selection while there is one (`performOnSelection`); otherwise they scroll.
    override func doCommand(by selector: Selector) {
        guard let list else {
            super.doCommand(by: selector)
            return
        }
        if keyEvent != nil, let keyboard = list.keyboardMoved(from: self) {
            keyboard.doCommand(by: selector, modifiers: keyEvent?.modifierFlags)
            return
        }
        list.reportingSelectionChange(AccessibilityTextChange(command: selector)) {
            if !list.performOnSelection(selector) {
                super.doCommand(by: selector)
            }
        }
    }

    /// Typing replaces the list's selection. Otherwise Space pages down and ⇧Space up, as in other documents that don't
    /// take typing.
    override func insertText(_ insertString: Any) {
        guard let list else {
            insertTyped(insertString)
            return
        }
        list.reportingSelectionChange(.edit) {
            insertTyped(insertString)
        }
    }

    private func insertTyped(_ insertString: Any) {
        // Keypad Enter with modifiers no key binding names (⇧) arrives as its character, U+0003: it's Return, as in a block.
        if (insertString as? String) == "\u{3}" {
            doCommand(by: #selector(NSResponder.insertNewline(_:)))
            return
        }
        if let list, list.engine.selection?.isEmpty == false {
            let text = (insertString as? String) ?? (insertString as? NSAttributedString)?.string ?? ""
            list.typeOverSelection(text, event: NSApp.currentEvent)
            return
        }
        guard (insertString as? String) == " ", list?.engine.blockSelection == nil else {
            NSSound.beep()
            return
        }
        if NSApp.currentEvent?.modifierFlags.contains(.shift) == true {
            scrollPageUp(nil)
        } else {
            scrollPageDown(nil)
        }
    }

    /// Tab and ⇧Tab move on to the next control, as they do from any view that doesn't take text.
    override func insertTab(_ sender: Any?) {
        window?.selectNextKeyView(self)
    }

    override func insertBacktab(_ sender: Any?) {
        window?.selectPreviousKeyView(self)
    }

    override func scrollPageDown(_ sender: Any?) { scroll(byPages: 1) }
    override func scrollPageUp(_ sender: Any?) { scroll(byPages: -1) }
    override func pageDown(_ sender: Any?) { scroll(byPages: 1) }
    override func pageUp(_ sender: Any?) { scroll(byPages: -1) }
    override func moveDown(_ sender: Any?) { scroll(byLines: 1) }
    override func moveUp(_ sender: Any?) { scroll(byLines: -1) }
    override func scrollLineDown(_ sender: Any?) { scroll(byLines: 1) }
    override func scrollLineUp(_ sender: Any?) { scroll(byLines: -1) }
    override func scrollToBeginningOfDocument(_ sender: Any?) { scroll(to: -.greatestFiniteMagnitude) }
    override func moveToBeginningOfDocument(_ sender: Any?) { scroll(to: -.greatestFiniteMagnitude) }
    override func scrollToEndOfDocument(_ sender: Any?) { scroll(to: .greatestFiniteMagnitude) }
    override func moveToEndOfDocument(_ sender: Any?) { scroll(to: .greatestFiniteMagnitude) }

    /// A page is the visible height less a line, so the line at the edge stays in view, as AppKit's own paging does.
    private func scroll(byPages pages: CGFloat) {
        guard let clip = enclosingScrollView?.contentView, let list else {
            return
        }
        let shown = clip.bounds.height - clip.contentInsets.top
        scroll(to: clip.bounds.minY + pages * max(shown - list.theme.pointsPerEm * 1.5, list.theme.pointsPerEm))
    }

    private func scroll(byLines lines: CGFloat) {
        guard let clip = enclosingScrollView?.contentView, let list else {
            return
        }
        scroll(to: clip.bounds.minY + lines * list.theme.pointsPerEm * 3)
    }

    private func scroll(to position: CGFloat) {
        guard let list else {
            return
        }
        let clip = list.contentView
        let limits = list.engine.scrollLimits
        clip.scroll(to: NSPoint(x: clip.bounds.minX, y: min(max(position, limits.lower), limits.upper)))
        list.reflectScrolledClipView(clip)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let list else {
            return
        }
        let isActive = window?.isKeyWindow == true && window?.firstResponder === self
        CanvasPainter.drawHighlight(highlight, isActive: isActive, blockRadius: (list.theme.pointsPerEm * 0.4).rounded(), in: dirtyRect)
        CanvasPainter.drawFindOutlines(findHighlights, in: dirtyRect)
        if let handle, handle.rect.insetBy(dx: -2, dy: -2).intersects(dirtyRect) {
            CanvasPainter.drawHandle(handle.rect, isHot: handle.isHot)
        }
        if let dropIndicator, dropIndicator.insetBy(dx: -6, dy: -6).intersects(dirtyRect) {
            CanvasPainter.drawDropIndicator(dropIndicator, accent: list.theme.accent)
        }
        CanvasPainter.draw(chrome, in: dirtyRect, theme: list.theme)
    }
}

extension BlockListCanvas {
    /// The task box at `point`, with a little room around it: the item it checks.
    func checkbox(at point: NSPoint) -> (leaf: Int, depth: Int)? {
        for item in chrome {
            if case let .checkbox(rect, _, leaf, depth) = item, rect.insetBy(dx: -3, dy: -3).contains(point) {
                return (leaf, depth)
            }
        }
        return nil
    }
}
